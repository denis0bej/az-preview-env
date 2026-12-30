#!/usr/bin/env bash
# Tests the scripts with stand-ins for az and gh. Never contacts Azure or GitHub.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export PATH="$PWD/tests/bin:$PATH" CALLS="$work/calls"
export GITHUB_OUTPUT="$work/output" GITHUB_STEP_SUMMARY="$work/summary"
export REPO=me/app PR_NUMBER=7 RG=rg-demo-pr-7
passed=0 failed=0

# run SCRIPT [ARGS]: runs a script with clean logs. Sets $status.
run() {
  : >"$CALLS"; : >"$GITHUB_OUTPUT"; : >"$GITHUB_STEP_SUMMARY"
  "scripts/$1" "${@:2}" >"$work/log" 2>&1
  status=$?
}
check() { # check NAME COMMAND...
  if "${@:2}"; then passed=$((passed + 1)); echo "ok    $1"
  else failed=$((failed + 1)); echo "FAIL  $1"; sed 's/^/      /' "$work/log" "$CALLS" "$GITHUB_OUTPUT"; fi
}
succeeded() { ((status == 0)); }
failed_run() { ((status != 0)); }
output_has() { grep -qx -- "$1" "$GITHUB_OUTPUT"; }
called() { grep -q -- "$1" "$CALLS"; }
not_called() { ! called "$1"; }

pr() { # pr STATE HEAD_REPO [LABEL...]
  jq -n --arg state "$1" --arg repo "$2" '{state: $state, head: {sha: "abc1234def", repo: {full_name: $repo}},
    labels: [$ARGS.positional[] | {name: .}]}' --args "${@:3}"
}

# decide.sh
FAKE_PR=$(pr open me/app); export FAKE_PR
run decide.sh; check "open PR deploys stateless by default" output_has template=stateless
FAKE_CONFIG='{"template":"webapp-db"}' run decide.sh; check "config chooses the database" output_has template=webapp-db
FAKE_CONFIG='{"template":"other"}' run decide.sh; check "unknown template fails" failed_run
FAKE_PR=$(pr open me/app preview:db) run decide.sh; check "label chooses the database" output_has template=webapp-db
FAKE_PR=$(pr open me/app preview:db preview:stateless) run decide.sh; check "stateless wins when both labels are set" output_has template=stateless
FAKE_PR=$(pr closed me/app) run decide.sh; check "closed PR is destroyed" output_has action=destroy
FAKE_PR=$(pr open other/app) run decide.sh; check "open fork is skipped" output_has action=skip
FAKE_PR=$(pr closed other/app) run decide.sh; check "closed fork is skipped" output_has action=skip

# ensure-rg.sh
group() { jq -n --arg owner "$1" --arg template "$2" --arg state "$3" \
  '{tags: {"managed-by": $owner, template: $template}, properties: {provisioningState: $state}}'; }
export LOCATION=testregion MAX_PREVIEWS=3 TEMPLATE=stateless
run ensure-rg.sh; check "new group is created" called "group create"
LOCATION="" run ensure-rg.sh; check "missing region fails before any Azure call" not_called az
FAKE_COUNT=3 run ensure-rg.sh; check "the cap blocks a new preview" not_called "group create"
check "the cap is reported" output_has limit_reached=true
export FAKE_EXISTS=true
FAKE_COUNT=3 FAKE_GROUP=$(group preview-env stateless Succeeded) run ensure-rg.sh; check "the cap does not block an update" called "group create"
FAKE_GROUP=$(group preview-env stateless Deleting) run ensure-rg.sh; check "waits for a group being deleted" called "group wait"
check "then creates it again" called "group create"
FAKE_GROUP=$(group preview-env webapp-db Succeeded) run ensure-rg.sh; check "database to stateless recreates the group" called "group delete"
TEMPLATE=webapp-db FAKE_GROUP=$(group preview-env stateless Succeeded) run ensure-rg.sh; check "stateless to database keeps the group" not_called "group delete"
FAKE_GROUP=$(group "" "" Succeeded) run ensure-rg.sh; check "someone else's group is refused" not_called "group create"

# destroy-rg.sh
FAKE_GROUP=$(group preview-env stateless Succeeded) run destroy-rg.sh; check "own group is deleted" called "group delete"
FAKE_GROUP=$(group "" "" Succeeded) run destroy-rg.sh; check "someone else's group is not deleted" not_called "group delete"
FAKE_EXISTS=false run destroy-rg.sh; check "missing group is fine" succeeded

# janitor.sh
old=$(date -u -d '-3 days' +%Y-%m-%dT%H:%M:%SZ) new=$(date -u +%Y-%m-%dT%H:%M:%SZ)
FAKE_GROUPS=$(jq -n --arg old "$old" --arg new "$new" '
  def g($name; $pr; $at; $state): {name: $name, properties: {provisioningState: $state},
    tags: {"managed-by": "preview-env", repo: "me/app", pr: $pr, deployed: $at}};
  [g("open-new"; "1"; $new; "Succeeded"), g("closed-new"; "2"; $new; "Succeeded"),
   g("open-old"; "1"; $old; "Succeeded"), g("unknown-new"; "500"; $new; "Succeeded"),
   g("closed-deleting"; "2"; $old; "Deleting")]')
export FAKE_GROUPS MAX_AGE_HOURS=48
run janitor.sh; check "janitor succeeds" succeeded
check "deletes a closed PR's group" called "delete --name closed-new"
check "deletes an old group" called "delete --name open-old"
check "keeps a current group" not_called "delete --name open-new"
check "keeps a new group when GitHub can't answer" not_called "delete --name unknown-new"
check "skips a group already being deleted" not_called "delete --name closed-deleting"
DRY_RUN=true run janitor.sh; check "dry run deletes nothing" not_called "group delete"
FAKE_GROUPS='[{"name":"no-tags","tags":{"managed-by":"preview-env"},"properties":{"provisioningState":"Succeeded"}}]' run janitor.sh
check "group without a date is reported, not deleted" failed_run

# comment.sh
run comment.sh <<<"hello"; check "first comment is created" called "method POST"
FAKE_COMMENT_ID=42 run comment.sh <<<"hello"; check "later comments update it" called "method PATCH repos/me/app/issues/comments/42"
run comment.sh --only-update <<<"hello"; check "only-update creates nothing" not_called "method POST"

echo "$passed passed, $failed failed"
((failed == 0))

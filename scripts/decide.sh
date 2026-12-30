#!/usr/bin/env bash
# Decides what this PR's preview should look like, from the PR's state right now
# instead of the event that started the run.
# Needs: REPO, PR_NUMBER, GH_TOKEN. Writes action, sha and template to GITHUB_OUTPUT.
set -euo pipefail

output() { echo "$1=$2" >>"$GITHUB_OUTPUT"; }

pr=$(gh api "repos/$REPO/pulls/$PR_NUMBER")
state=$(jq -r '.state' <<<"$pr")
sha=$(jq -r '.head.sha' <<<"$pr")
head_repo=$(jq -r '.head.repo.full_name // ""' <<<"$pr")

if [[ "$head_repo" != "$REPO" ]]; then
  output action skip
  echo "Previews are only for branches in $REPO, not for forks." >>"$GITHUB_STEP_SUMMARY"
  exit 0
fi

if [[ "$state" != "open" ]]; then
  output action destroy
  exit 0
fi

has_label() { jq -e --arg name "$1" 'any(.labels[]; .name == $name)' <<<"$pr" >/dev/null; }

# Labels win over the app's config file. The cheaper template wins a tie.
if has_label preview:stateless; then
  template=stateless
elif has_label preview:db; then
  template=webapp-db
else
  config=$(gh api -H 'Accept: application/vnd.github.raw+json' \
    "repos/$REPO/contents/preview.config.json?ref=$sha" 2>/dev/null) || config='{}'
  template=$(jq -r '.template // "stateless"' <<<"$config")
fi

case "$template" in
  stateless | webapp-db) ;;
  *)
    echo "::error::Unknown template in preview.config.json. Use stateless or webapp-db."
    exit 1
    ;;
esac

output action deploy
output sha "$sha"
output template "$template"
echo "Deploying \`${sha:0:7}\` with the \`$template\` template." >>"$GITHUB_STEP_SUMMARY"

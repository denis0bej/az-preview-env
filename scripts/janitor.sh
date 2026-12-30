#!/usr/bin/env bash
# Deletes previews whose PR is closed or that are too old.
# Only groups tagged managed-by=preview-env are ever considered.
# Needs: MAX_AGE_HOURS, GH_TOKEN. DRY_RUN=true only prints what it would do.
set -euo pipefail

now=$(date -u +%s)
failed=0

groups=$(az group list --tag managed-by=preview-env --output json)

while IFS=$'\t' read -r name repo pr deployed; do
  [[ -n "$name" ]] || continue

  reason=""
  if [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && "$pr" =~ ^[0-9]+$ ]]; then
    # If GitHub can't answer, only the age rule applies.
    state=$(gh api "repos/$repo/pulls/$pr" --jq .state 2>/dev/null) || state=unknown
    [[ "$state" == "closed" ]] && reason="PR $repo#$pr is closed"
  fi

  if [[ -z "$reason" ]]; then
    if ! deployed_at=$(date -u -d "$deployed" +%s 2>/dev/null) || [[ "$deployed" == "-" ]]; then
      echo "::warning::$name has no valid 'deployed' tag. Check it by hand."
      failed=1
      continue
    fi
    age=$(((now - deployed_at) / 3600))
    ((age >= MAX_AGE_HOURS)) && reason="last deployed $age hours ago"
  fi

  if [[ -z "$reason" ]]; then
    echo "Keep   $name"
  elif [[ "${DRY_RUN:-false}" == "true" ]]; then
    echo "Would delete $name: $reason"
  else
    echo "Delete $name: $reason"
    az group delete --name "$name" --yes --no-wait || failed=1
  fi
done < <(jq -r '.[] | select(.properties.provisioningState != "Deleting")
  | [.name, .tags.repo // "-", .tags.pr // "-", .tags.deployed // "-"] | @tsv' <<<"$groups")

exit "$failed"

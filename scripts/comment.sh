#!/usr/bin/env bash
# Creates or updates the single preview comment on a PR.
# Usage: comment.sh [--only-update] < body.md   Needs: REPO, PR_NUMBER, GH_TOKEN.
set -euo pipefail

marker='<!-- preview-env -->'
body="$marker
$(cat)"

id=$(gh api --paginate "repos/$REPO/issues/$PR_NUMBER/comments?per_page=100" \
  --jq ".[] | select(.user.type == \"Bot\" and (.body | startswith(\"$marker\"))) | .id" | sed -n 1p)

if [[ -n "$id" ]]; then
  gh api --method PATCH "repos/$REPO/issues/comments/$id" -f body="$body" --silent
elif [[ "${1:-}" != "--only-update" ]]; then
  gh api --method POST "repos/$REPO/issues/$PR_NUMBER/comments" -f body="$body" --silent
fi

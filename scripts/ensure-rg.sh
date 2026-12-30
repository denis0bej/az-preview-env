#!/usr/bin/env bash
# Creates or reuses the PR's resource group.
# Needs: RG, REPO, PR_NUMBER, TEMPLATE, LOCATION, MAX_PREVIEWS.
set -euo pipefail

if [[ -z "$LOCATION" ]]; then
  echo "::error::Set \"location\" in infra/settings.json to a region your subscription allows."
  exit 1
fi

wait_until_deleted() {
  echo "Waiting for $RG to finish deleting."
  az group wait --name "$RG" --deleted --timeout 1200
}

exists=$(az group exists --name "$RG")
if [[ "$exists" == "true" ]]; then
  group=$(az group show --name "$RG" --output json)
  if [[ $(jq -r '.tags["managed-by"] // ""' <<<"$group") != "preview-env" ]]; then
    echo "::error::$RG exists but was not created by preview-env, so it was left alone."
    exit 1
  fi
  if [[ $(jq -r '.properties.provisioningState' <<<"$group") == "Deleting" ]]; then
    wait_until_deleted
    exists=false
  elif [[ $(jq -r '.tags.template // ""' <<<"$group") == "webapp-db" && "$TEMPLATE" == "stateless" ]]; then
    # A normal deployment would leave the database behind, still costing money.
    echo "Switching to stateless, so the group is recreated without the database."
    az group delete --name "$RG" --yes
    exists=false
  fi
fi

if [[ "$exists" == "false" ]]; then
  count=$(az group list --tag managed-by=preview-env \
    --query "[?name != '$RG' && properties.provisioningState != 'Deleting'] | length(@)" --output tsv)
  if ((count >= MAX_PREVIEWS)); then
    echo "::error::$count previews are already running and the limit is $MAX_PREVIEWS. Close another PR first."
    echo "limit_reached=true" >>"$GITHUB_OUTPUT"
    exit 1
  fi
fi

az group create --name "$RG" --location "$LOCATION" --output none --tags \
  managed-by=preview-env \
  "repo=$REPO" \
  "pr=$PR_NUMBER" \
  "template=$TEMPLATE" \
  "deployed=$(date -u +%Y-%m-%dT%H:%M:%SZ)"

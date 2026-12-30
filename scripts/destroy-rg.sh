#!/usr/bin/env bash
# Starts deleting the PR's resource group, if preview-env created it. Needs: RG.
set -euo pipefail

if [[ $(az group exists --name "$RG") != "true" ]]; then
  echo "$RG does not exist, so there is nothing to delete."
  exit 0
fi

owner=$(az group show --name "$RG" --query 'tags."managed-by"' --output tsv)
if [[ "$owner" != "preview-env" ]]; then
  echo "::error::$RG was not created by preview-env, so it was left alone."
  exit 1
fi

az group delete --name "$RG" --yes --no-wait
echo "Deletion of $RG has started."

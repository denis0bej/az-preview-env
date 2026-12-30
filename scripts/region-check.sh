#!/usr/bin/env bash
# Finds a region where this subscription can run previews. Run it by hand.
#   region-check.sh                 show the subscription's region policy (free)
#   region-check.sh --probe REGION  create a B1 plan and a B1ms database there,
#                                   then delete both (costs a few cents)
set -euo pipefail

if [[ "${1:-}" != "--probe" ]]; then
  az policy assignment list --disable-scope-strict-match \
    --query "[?contains(displayName, 'Allowed resource')].{policy: displayName, parameters: parameters}" \
    --output json
  exit
fi

region=${2:?Usage: region-check.sh --probe REGION}
rg="rg-preview-probe-$region"
suffix=$(openssl rand -hex 4)

if [[ $(az group exists --name "$rg") == "true" ]]; then
  echo "$rg already exists. Delete it first." >&2
  exit 1
fi
trap 'echo "Deleting $rg"; az group delete --name "$rg" --yes --no-wait' EXIT

az group create --name "$rg" --location "$region" --output none
result=0
if az appservice plan create --name "plan-$suffix" --resource-group "$rg" \
  --is-linux --sku B1 --output none; then
  echo "OK      App Service B1 in $region"
else
  echo "FAILED  App Service B1 in $region"
  result=1
fi
if az postgres flexible-server create --name "psql-$suffix" --resource-group "$rg" \
  --location "$region" --tier Burstable --sku-name Standard_B1ms --storage-size 32 \
  --version 17 --public-access None --admin-user previewadmin \
  --admin-password "Aa1$(openssl rand -hex 16)" --yes --output none; then
  echo "OK      PostgreSQL B1ms in $region"
else
  echo "FAILED  PostgreSQL B1ms in $region"
  result=1
fi
exit "$result"

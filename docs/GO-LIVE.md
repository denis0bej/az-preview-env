# Switching previews on

**Nothing runs in Azure until these steps are done.** The code is off in three ways: the app repo has no caller workflow, the `PREVIEWS_ENABLED` variable isn't set, and the nightly schedule is commented out.

## 1. Choose a region

Sign in with `az login`, then:

```bash
scripts/region-check.sh                        # shows your allowed regions, free
scripts/region-check.sh --probe swedencentral  # example; creates and deletes test resources, a few cents
```

Before probing, register the services once:

```bash
for p in Microsoft.Web Microsoft.Network Microsoft.DBforPostgreSQL Microsoft.ManagedIdentity; do
  az provider register --namespace "$p" --wait
done
```

Put the first region where both checks say `OK` in `location` in `infra/settings.json`, and merge that to `main`.

## 2. Try each template by hand

```bash
az group create --name rg-manual-test --location REGION --tags managed-by=manual
az deployment group create --resource-group rg-manual-test \
  --template-file infra/templates/stateless.bicep --parameters prNumber=0
az group delete --name rg-manual-test --yes
```

For `webapp-db.bicep`, also pass `databasePassword="Aa1$(openssl rand -hex 16)"`.

## 3. Create the Azure identity

```bash
az deployment sub create --location REGION --template-file infra/bootstrap/main.bicep \
  --parameters location=REGION alertEmail=YOU@EXAMPLE.COM --query properties.outputs
```

If your subscription doesn't support budgets, leave out `alertEmail`.

## 4. Set up GitHub

| | `az-preview-demo-app` | `az-preview-env` |
|---|---|---|
| Visibility | Public, unless you have GitHub Pro | Public |
| Environment | `preview`, limited to branch pattern `refs/pull/*/merge` | `janitor`, limited to `main` |
| Repository variables | `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` from step 3, and `PREVIEWS_ENABLED` = `true` | The same four |
| Labels | `preview:db`, `preview:stateless` | None |

## 5. Turn it on

1. Copy `examples/caller.yml` to `.github/workflows/preview.yml` in the app repo.
2. Open a PR and run the tests in section 10 of the [plan](PLAN.md).
3. Run **Clean up old previews** by hand as a dry run, then uncomment its schedule.

If sign-in fails with `AADSTS70021`, wait a few minutes and retry. If it still fails, compare the subject in the error with the two in `infra/bootstrap/main.bicep`.

## Turning it off

Close all open PRs or delete the groups tagged `managed-by=preview-env` **first**, then set `PREVIEWS_ENABLED` to `false`. The variable also stops cleanup, so running previews would otherwise keep costing money.

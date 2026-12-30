# Build plan: Azure preview environments for pull requests

Last updated: 2026-12-30. Status: the app runs locally and the preview code is written, but nothing has been deployed to Azure.

**Automatic deployment stays off until the owner gives an explicit OK.** The steps to switch it on are in [GO-LIVE.md](GO-LIVE.md).

## 1. Goal

When someone opens a pull request in the example app, GitHub Actions builds it, creates a dedicated Azure resource group, deploys a chosen Bicep template and comments the live URL on the PR. A new push updates the preview. Closing the PR deletes the whole resource group.

**In scope:** two templates (web app; web app with a private database), sign-in to Azure without stored passwords, automatic cleanup, cost guardrails, evidence for the course report.

**Out of scope:** production deployment, custom domains, AKS, Spot VMs (see [section 9](#9-cost)), previews for PRs from forks.

## 2. Decisions

| Topic | Decision | Reason |
|---|---|---|
| Subscription | Azure for Students | Confirmed |
| Region | **Unknown, found in Phase 0** | Each student subscription has its own short list of allowed regions |
| Repositories | Platform and example app are separate | Requested; it also shows the platform can serve any app |
| Compute | App Service, Linux, B1, one plan per PR | Cheapest tier that supports VNet integration; Spot isn't offered on this subscription |
| Database | PostgreSQL Flexible Server, B1ms, 32 GB | Supports private endpoints; the student offer includes 750 free hours |
| Example app | Node.js 24, Express, `pg` | Small, quick to build, supported on App Service Linux |
| Azure identity | User-assigned managed identity | Needs no app registration, which a university directory may block |
| Infrastructure code | Bicep | Requested |
| Default template | `stateless` | Cheaper; the database is opt-in per PR |

## 3. Architecture

```mermaid
flowchart LR
  subgraph GH[GitHub]
    PR[Pull request in az-preview-demo-app] --> C[Caller workflow]
    C --> R[Reusable workflow in az-preview-env]
    J[Nightly janitor in az-preview-env]
  end
  R -- OIDC --> ID[Managed identity]
  J -- OIDC --> ID
  ID --> RG
  subgraph RG["rg-demo-pr-N (one per PR)"]
    W[Web app, public HTTPS] -- outbound --> SA[snet-app]
    SA -- 5432 --> PE[Private endpoint in snet-data]
    PE --> DB[(PostgreSQL, public access off)]
    DNS[Private DNS zone] -. resolves DB name .-> SA
  end
  R -- URL comment --> PR
```

The database half exists only in the `webapp-db` template.

### Repository layout

```text
az-preview-env/                      platform
├── .github/workflows/
│   ├── preview.yml                  reusable (workflow_call): decide, build, deploy, destroy
│   ├── janitor.yml                  nightly schedule + manual run
│   └── validate.yml                 Bicep build/lint and shellcheck on platform PRs
├── infra/
│   ├── bootstrap/main.bicep         one-time: identity, credentials, role
│   ├── modules/                     network, appservice, postgres, private-endpoint
│   └── templates/                   stateless.bicep, webapp-db.bicep
├── scripts/                         shell scripts used by the workflows, plus region-check.sh
├── tests/                           script tests with stand-ins for az and gh
├── examples/caller.yml              the file that switches previews on in an app repo
└── docs/                            this plan, GO-LIVE.md, report evidence

az-preview-demo-app/                 example app
├── .github/workflows/preview.yml    short caller, added only at go-live
├── Dockerfile, compose.yaml         local run with a database
├── src/, test/, package.json, package-lock.json
└── preview.config.json              { "template": "stateless" }
```

The reusable workflow runs in the app repo's context, so it must check out its own Bicep files explicitly. It uses `job.workflow_repository` and `job.workflow_sha`, so templates always match the workflow version that is running.

## 4. Preview lifecycle

One workflow handles every PR event. It **reads the PR's current state from the GitHub API and makes Azure match it**, instead of trusting the event that started it.

```yaml
# az-preview-demo-app/.github/workflows/preview.yml (shortened from examples/caller.yml)
on:
  pull_request:
    types: [opened, synchronize, reopened, labeled, unlabeled, closed]
concurrency:
  group: preview-pr-${{ github.event.pull_request.number }}
  cancel-in-progress: false
jobs:
  preview:
    permissions: { contents: read, pull-requests: write, id-token: write }
    uses: denis0bej/az-preview-env/.github/workflows/preview.yml@main
    with:
      app-name: demo
```

| Job | Runs when | Does | Azure access |
|---|---|---|---|
| `decide` | Always | Skips forks; reads PR state, head SHA, labels and config; picks the template | No |
| `build` | PR is open | `npm ci`, tests, production zip, uploads artifact | **No.** This job runs PR code |
| `deploy` | PR is open | Ensures the group, deploys Bicep, deploys the zip, checks health, comments the URL | Yes |
| `destroy` | PR is closed | `az group delete --yes --no-wait`, updates the comment | Yes |

**Why this handles races.** Runs for the same PR never overlap. GitHub keeps one waiting run per concurrency group and drops older waiting ones. Because each run acts on live state, the last one to run always gives the right result, even with quick close, reopen and push sequences.

### Deploy steps

1. **Check the group's state.** If it is `Deleting`, run `az group wait --deleted --timeout 1200`, then continue.
2. **Handle a template change.** Switching from `webapp-db` to `stateless` deletes and recreates the group, because a normal Bicep deployment wouldn't remove the database.
3. **Check the cap** before creating a new group. Count the other groups tagged `managed-by=preview-env`. At 3 or more, stop and say so on the PR.
4. **Create the group** `rg-demo-pr-<number>` with its tags.
5. **Deploy the Bicep template.** Resource names use `uniqueString(resourceGroup().id)`.
6. **Deploy the zip** with `az webapp deploy`.
7. **Check `/healthz`** for up to 5 minutes. It must return the expected commit SHA, which the build writes into the package, so an old version can't pass.
8. **Update one PR comment**, found by a hidden marker: URL, template, commit, time, resource group. On failure it links to the run log.

**Tags:** `managed-by=preview-env`, `repo`, `pr`, `template`, `deployed` (UTC time of the last deployment).

**Template choice:** the `preview:db` or `preview:stateless` label wins, then `preview.config.json`, then `stateless`. If both labels are present, use `stateless`. The app's config can choose only a template. Region, sizes and the cap live in the platform repo, so a PR can't raise its own cost.

### Janitor

Runs nightly in the platform repo and can be started by hand. It considers only groups tagged `managed-by=preview-env` and deletes one if its PR is closed or its last deployment was over 48 hours ago. A new push brings an expired preview back. If the GitHub lookup fails, it applies only the age rule. It has a dry-run option and never selects by name pattern alone.

It also covers one known gap: GitHub doesn't run `pull_request` workflows while a PR has a merge conflict, so closing a conflicted PR won't trigger `destroy`. That preview lasts until the next nightly run.

## 5. Azure sign-in and security

GitHub issues a short-lived token for each run and Azure exchanges it for access. No Azure password is stored. Two credentials go on one managed identity:

| Used by | Trusted subject |
|---|---|
| Previews | `repo:denis0bej@188545922/az-preview-demo-app@1518448702:environment:preview` |
| Janitor | `repo:denis0bej@188545922/az-preview-env@1498125331:environment:janitor` |

- **The app repo is the trusted one for previews.** A reusable workflow gets a token for the repo that called it, not the repo it is stored in.
- **The numbers are required.** Repositories created after July 15, 2026 use subjects that include owner and repo IDs. Phase 0 prints the real `sub` claim to confirm both strings.
- **Create the two credentials one after the other.** Parallel creation on a managed identity fails with a 409 error. New credentials can also take a few minutes to work, so sign-in retries.
- **Environments limit who can sign in.** `preview` allows only `refs/pull/*/merge`; `janitor` allows only `main`.

**The app repo must be public, or the account must have GitHub Pro.** GitHub Free doesn't support environments in private repos. The repo was created private, so its visibility must be changed before Phase 0 ends. Public also lets the janitor read PR state without an extra token.

| Risk | Control |
|---|---|
| A fork PR runs code with Azure access | Skipped in `decide`; GitHub also gives forks a read-only token. The notice goes in the run summary, because that token can't comment |
| A malicious dependency steals the Azure token during build | `build` has no `id-token` permission and is separate from `deploy` |
| `pull_request_target` misuse | Not used at all. GitHub has also blocked it by default in public repos since December 2, 2026 |
| Identity has too much access | Contributor on the subscription, needed to create groups. It can't grant roles. Accepted for a dedicated student subscription and stated in the report |
| Someone with write access edits the caller workflow | Accepted while the repo has one owner. Phase 5 can also require the token to come from the platform's workflow |
| Database password leaks | Random per deployment, masked in logs, passed as a secure parameter, stored only in app settings, gone with the group |

## 6. Templates and networking

Each PR gets its own VNet, `10.20.0.0/24`. The ranges can repeat because the VNets are never connected.

| Subnet | Range | Settings |
|---|---|---|
| `snet-app` | `10.20.0.0/27` | Delegated to `Microsoft.Web/serverFarms`; nothing else can use it |
| `snet-data` | `10.20.0.32/27` | `privateEndpointNetworkPolicies: 'Enabled'`, otherwise its NSG is ignored |

### Template 1: `stateless`

B1 plan, web app (HTTPS only, TLS 1.2 or later, FTP off), VNet, `snet-app` and its NSG.

The web app isn't inside the VNet. Only its **outbound** traffic uses `snet-app`, so that NSG can't filter visitors. Restricting visitors would need App Service access restrictions. The report should say this plainly.

### Template 2: `webapp-db`

Everything in template 1, plus `snet-data`, PostgreSQL, a private endpoint and the private DNS zone `privatelink.postgres.database.azure.com`, linked to the VNet.

Create PostgreSQL in **public access mode with public access disabled**. Servers created in VNet-integrated mode can't have private endpoints.

| NSG on `snet-data` | Source | Port | Action |
|---|---|---|---|
| 100 inbound | `10.20.0.0/27` | TCP 5432 | Allow |
| 4000 inbound | `VirtualNetwork` | Any | Deny |

GitHub's runners can't reach the database, so **the app creates its own table and seed data at startup**.

## 7. Example app

A small guestbook that makes each preview easy to recognise in a demo.

| Route | Behaviour |
|---|---|
| `/` | Shows PR number, commit and template. With a database, lists messages and accepts new ones |
| `/healthz` | Returns 200 and the commit SHA. With a database, also runs `SELECT 1` |
| `/debug/db` | Shows the IP the database name resolves to, as proof that it is private. No credentials |

Without `DATABASE_URL` it runs in stateless mode. It runs locally with `npm start`, or with a database through `docker compose up`. Tests use Node's built-in runner. User text is escaped and queries are parameterised, because previews are public.

## 8. Build phases

Each phase ends with something to demo. **Phases 0 to 3 make a complete project.** Ticked items are written and checked without Azure; a phase is done only when its Azure test passes.

### Phase 0: Check the subscription and set up sign-in

- [ ] Find the allowed regions: in the portal, **Policy > Authoring > Assignments > Allowed resource deployment regions**, or:
  ```bash
  az policy assignment list --disable-scope-strict-match \
    --query "[?contains(displayName, 'Allowed resource')].parameters" -o json
  ```
- [ ] Register `Microsoft.Web`, `Microsoft.Network`, `Microsoft.DBforPostgreSQL` and `Microsoft.ManagedIdentity`.
- [ ] In each allowed region, **create a real B1 plan and B1ms server, then delete them**. Lists of available sizes don't show every student limit. Choose the first region where both work.
- [ ] Make `az-preview-demo-app` public, or confirm GitHub Pro.
- [ ] Deploy `infra/bootstrap/main.bicep`: `rg-preview-platform`, identity, two credentials, Contributor role.
- [ ] Create the GitHub environments and add the client, tenant and subscription IDs as variables.
- [ ] Add budget alerts at $20 and $50. If this offer doesn't support budgets, check the credit balance weekly.

**Done when** a test PR in the app repo runs `az account show` through the reusable workflow, and the region is recorded in section 2.

### Phase 1: Web app and stateless template

- [x] Build the example app and its tests.
- [x] Write the `network` and `appservice` modules and `stateless.bicep`.
- [ ] Deploy by hand, then delete.

**Done when** the app answers over HTTPS, a second deployment succeeds unchanged, and `az group delete` leaves nothing behind.

### Phase 2: Automatic previews

- [x] Write the reusable workflow, the caller, `ensure-rg.sh` and the PR comment.
- [x] Add `validate.yml` to the platform repo.

**Done when** tests 1 to 5 in section 10 pass.

### Phase 3: Private database

- [x] Write the `postgres` and `private-endpoint` modules and `webapp-db.bicep`.
- [x] Add label selection and template switching.

**Done when** tests 6 to 9 pass. This is the riskiest phase, because private DNS mistakes appear only at runtime.

### Phase 4: Guardrails

- [x] Add the janitor, the cap and the wait for groups still being deleted.

**Done when** tests 10 to 13 pass.

### Phase 5: Optional extras

- Accept only tokens from the platform's workflow, by matching `job_workflow_ref` (an Azure preview feature).
- Add App Insights, or a cost estimate in the PR comment.
- Write a comparison of App Service, Spot VMs and AKS for the report.

## 9. Cost

| Per preview | USD per hour | USD per month if forgotten |
|---|---|---|
| App Service B1 | 0.018 | 13 |
| **Stateless total** | **about 0.02** | **about 13** |
| PostgreSQL B1ms | 0.017 to 0.021 | 12 to 15 |
| PostgreSQL storage, 32 GB | 0.005 | 4 |
| Private endpoint | 0.01 | 7 |
| Private DNS zone | under 0.001 | 0.50 |
| **With database total** | **about 0.05** | **about 40** |

B1 is a November 2026 East US price and B1ms was checked in December 2026, both from third-party price lists. Storage, endpoint and DNS prices are estimates. Confirm all of them in the [Azure calculator](https://azure.microsoft.com/pricing/calculator/) once the region is known.

Ten database previews of 8 hours each cost about $4, against $100 of student credit. The real risk is a forgotten preview, which is why the cap and the janitor exist.

**Why not Spot?** Azure offers Spot VMs only on Enterprise Agreement, Pay-As-You-Go, Sponsored and CSP subscriptions. It stays in the report as a comparison.

## 10. Acceptance tests

| # | Test | Expected result |
|---|---|---|
| 1 | Open a PR | URL comment appears and the page shows the PR's commit |
| 2 | Push a commit | Same URL and same comment, new commit |
| 3 | Close the PR | Resource group is gone |
| 4 | Push twice quickly, then close | Ends deleted |
| 5 | Open a PR from a fork | No Azure sign-in; the run summary explains why |
| 6 | Add `preview:db` | Messages survive an app restart |
| 7 | Open `/debug/db` | IP is in `10.20.0.32/27` |
| 8 | Connect to the database from a laptop | Refused or times out |
| 9 | Change NSG rule 100 to Deny, then restore it | App loses the database, then recovers |
| 10 | Close and reopen within a minute | Waits for deletion, then redeploys unaided |
| 11 | Open a fourth preview | Stops with a clear comment |
| 12 | Run the janitor on an old test group and an untagged group | Deletes only the tagged one |
| 13 | Close a PR that has a merge conflict | The janitor removes its preview |

Save a screenshot or log link for each in `docs/evidence/` for the report.

## 11. Risks

| Risk | Sign | Response |
|---|---|---|
| No App Service quota | `Current Limit (Basic VMs): 0` | Try the next region, then request quota in the portal. Last resort: Container Apps, which changes the app and network modules |
| PostgreSQL blocked in the region | Location or offer restriction error | Try the next region, then Azure SQL Database with its own private DNS zone |
| VNet won't delete because App Service still holds the subnet | Group delete fails | The janitor retries. If it repeats, run Azure's `purgeUnusedVirtualNetworkIntegration` action |
| Sign-in fails | `AADSTS70021` | Retry after a few minutes, then compare the token's `sub` with section 5 |
| Janitor stops running | GitHub disables schedules in public repos after 60 days without activity | Re-enable it; delete all previews when the project ends |

## 12. Needed from the owner

1. **Explicit OK to switch on automatic deployment.**
2. **Allowed regions**, from the portal page in Phase 0.
3. **Make `az-preview-demo-app` public**, or confirm GitHub Pro.
4. **Run the one-time bootstrap** while signed in to Azure as the subscription owner.
5. **The course deadline and report format**, if there are any.

## Sources

- GitHub: [OIDC claims](https://docs.github.com/en/actions/reference/security/oidc), [contexts](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts), [environments by plan](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments), [environment rules for PR events](https://github.blog/changelog/2025-11-07-actions-pull_request_target-and-environment-branch-protections-changes/), [`pull_request_target` blocked by default](https://github.blog/changelog/2026-11-02-pull_request_target-blocked-by-default-december-2)
- Microsoft: [GitHub immutable subjects](https://learn.microsoft.com/entra/workload-id/workload-identities-github-immutable-subjects), [federated credential limits](https://learn.microsoft.com/en-au/Entra/workload-id/workload-identity-federation-considerations), [App Service VNet integration](https://learn.microsoft.com/azure/app-service/overview-vnet-integration), [PostgreSQL Private Link](https://learn.microsoft.com/azure/postgresql/network/concepts-networking-private-link), [Spot VMs](https://learn.microsoft.com/en-us/azure/virtual-machines/spot-vms), [Azure for Students](https://azure.microsoft.com/en-us/free/students/)
- Student limits: [allowed regions](https://learn.microsoft.com/en-us/answers/questions/5826596/my-subscription-is-restricted-to-certain-regions-i), [reported SKU and quota limits](https://techcommunity.microsoft.com/discussions/microsoft-learn-for-educators/sku-quota-and-policy-restrictions-on-azure-for-students-and-free-subscriptions/4525160)
- Prices: [App Service](https://www.usage.ai/blogs/azure/app-service-pricing/), [PostgreSQL B1ms](https://www.bytebase.com/dbcost/azure-flexible/instance/B1ms/)

# az-preview-env

Gives every pull request its own temporary Azure environment, posts the live URL on the PR, and deletes everything when the PR closes.

**Status:** the code is written but switched off. Nothing has been deployed to Azure yet.

- [Build plan](docs/PLAN.md)
- [How to switch it on](docs/GO-LIVE.md)

| Repository | Holds |
|---|---|
| `az-preview-env` (this one) | Bicep templates, the reusable GitHub Actions workflow, nightly cleanup, one-time Azure setup |
| [`az-preview-demo-app`](https://github.com/denis0bej/az-preview-demo-app) | The example web app whose pull requests get previews |

## Check the code

None of these contact Azure:

```bash
az bicep build --file infra/templates/webapp-db.bicep --stdout >/dev/null
shellcheck scripts/*.sh
tests/run.sh
```

# az-preview-env

Gives every pull request its own temporary Azure environment, posts the live URL on the PR, and deletes everything when the PR closes.

**Status:** planning. Nothing is deployed yet. Read the [build plan](docs/PLAN.md).

| Repository | Holds |
|---|---|
| `az-preview-env` (this one) | Bicep templates, the reusable GitHub Actions workflow, nightly cleanup, one-time Azure setup |
| [`az-preview-demo-app`](https://github.com/denis0bej/az-preview-demo-app) | The example web app whose pull requests get previews |

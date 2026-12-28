# FastAPI Docs Pages

Publish static API docs (Swagger UI and/or Redocly) to GitHub Pages for `main` and each same-repo PR — and append preview links to the PR description.

[![GitHub release](https://img.shields.io/github/v/release/dytsou/fastAPI-docs-pages)](https://github.com/dytsou/fastAPI-docs-pages/releases)
[![CI](https://github.com/dytsou/fastAPI-docs-pages/actions/workflows/ci.yml/badge.svg)](https://github.com/dytsou/fastAPI-docs-pages/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[English](README.md) · [繁體中文](README-zh.md)

## Table of contents

- [Quick Start](#quick-start)
- [Save CI minutes with path filters](#save-ci-minutes-with-path-filters)
- [URLs](#urls)
- [Renderers](#renderers)
- [Workflow inputs](#workflow-inputs)
- [Export contract](#export-contract)
- [Composite actions](#composite-actions)
- [Deployment](#deployment)
- [Support](#support)
- [Contributing](#contributing)
- [Important Notes](#important-notes)

## Quick Start

1. **Enable GitHub Pages** — Settings → Pages → Source: **GitHub Actions**. Optionally protect the `github-pages` environment.
2. **Add a caller workflow** (replace the export command with how your repo writes OpenAPI JSON):  
Adjust the globs to match your layout (e.g. `src/**`, `app/**`). Keep `workflow_dispatch` unfiltered so you can force a full site rebuild.

```yaml
# .github/workflows/api-docs-pages.yml
name: API Docs Pages

# Prefer path filters so docs only rebuild when OpenAPI inputs change
on:
  push:
    branches: [main]
    paths:
      - "backend/**"                           # app that owns the OpenAPI schema
      - ".github/workflows/api-docs-pages.yml" # redeploy when the caller changes
  pull_request:
    types: [opened, synchronize, reopened, closed]
    paths:
      - "backend/**"
      - ".github/workflows/api-docs-pages.yml"
  workflow_dispatch:                           # always allow a manual rebuild

permissions:
  contents: read
  pages: write
  id-token: write
  pull-requests: write

jobs:
  api-docs:
    uses: dytsou/fastAPI-docs-pages/.github/workflows/publish.yml@v1
    with:
      setup-command: |
        cd backend && uv python install 3.13 && uv sync --locked --no-build
      export-command: |
        PYTHONPATH="$API_DOCS_TREE_ROOT/backend" \
          uv run --locked --project "$API_DOCS_WORKSPACE/backend" \
          python scripts/export_openapi.py -o "$API_DOCS_TREE_ROOT/backend/openapi.json"
      openapi-path: backend/openapi.json
      title: My API
```

3. **Open the preview** after the workflow is green — see [URLs](#urls).

### Basic Usage

Only `export-command` is required. Defaults write `openapi.json` at the tree root:

```yaml
jobs:
  api-docs:
    uses: dytsou/fastAPI-docs-pages/.github/workflows/publish.yml@v1
    with:
      export-command: ./scripts/export-openapi.sh
```

### Example (FastAPI + uv)

Tooling stays in the primary checkout; app code comes from each git tree being built:

```yaml
with:
  setup-command: |
    cd backend && uv python install 3.13 && uv sync --locked --no-build
  export-command: |
    PYTHONPATH="$API_DOCS_TREE_ROOT/backend" \
      uv run --locked --project "$API_DOCS_WORKSPACE/backend" \
      python scripts/export_openapi.py -o "$API_DOCS_TREE_ROOT/backend/openapi.json"
  openapi-path: backend/openapi.json
  title: SocratesBot API
  renderer: both
```

## URLs


| Surface | Path |
| ------- | ---- |
| Main (default docs) | `https://<owner>.github.io/<repo>/docs/` |
| Main (Redocly, `renderer: both`) | `https://<owner>.github.io/<repo>/redoc/` |
| Same-repo PR | `https://<owner>.github.io/<repo>/pr-preview/pr-<n>/docs/` |


After deploy, same-repo PRs get these links appended at the **end** of the PR body (CI-owned markers; no template stubs required).

## Renderers

Set `renderer` on the reusable workflow (or `build-site` / `assemble`):


| Value | Output |
| ----- | ------ |
| `swagger` (default) | Swagger UI at `/docs/` |
| `redocly` | Redocly HTML at `/docs/` |
| `both` | Swagger UI at `/docs/` and Redocly at `/redoc/` |

Redocly builds use a pinned `@redocly/cli` (Redoc 3, `build-docs --inlineBundle`) via `npx`. Node.js is set up automatically when needed.

### Example (Redocly only)

```yaml
with:
  export-command: ./scripts/export-openapi.sh
  renderer: redocly
```

## Workflow inputs

Reusable workflow: `dytsou/fastAPI-docs-pages/.github/workflows/publish.yml@v1`

The ref you pin covers the whole workflow, including its helper scripts (v1.4.5 and later). `@v1` picks up new releases automatically; a release tag or commit SHA stays fixed until you change it.


| Name | Required | Default | Description |
| :--- | :--- | :--- | :--- |
| `export-command` | Yes | — | Shell that writes `openapi-path` for the current tree |
| `openapi-path` | No | `openapi.json` | OpenAPI file path relative to each tree root |
| `working-directory` | No | `.` | Directory (relative to tree root) where `export-command` runs |
| `setup-command` | No | _(empty)_ | One-time setup in the primary checkout (e.g. `uv sync`) |
| `title` | No | `API docs` | HTML title for the docs page |
| `renderer` | No | `swagger` | `swagger`, `redocly`, or `both` |
| `pages-out` | No | `_site` | Directory uploaded as the Pages artifact |

## Export contract

For each git tree (default branch + open same-repo PRs), the workflow runs `export-command` with:


| Env | Meaning |
| --- | ------- |
| `API_DOCS_TREE_ROOT` | Absolute path to that tree’s worktree |
| `API_DOCS_WORKSPACE` | Primary `actions/checkout` workspace (install toolchains here) |

`export-command` must create the file at `openapi-path` (relative to the tree root). This action never imports your application code.

## Composite actions

Prefer the reusable workflow. Use these when you need a custom deploy pipeline:


| Action | Purpose |
| ------ | ------- |
| `dytsou/fastAPI-docs-pages/build-site@v1` | One `openapi.json` → static site |
| `dytsou/fastAPI-docs-pages/assemble@v1` | Main + PR previews |
| `dytsou/fastAPI-docs-pages/upsert-pr-body@v1` | Append / update PR body links |
| `dytsou/fastAPI-docs-pages/upsert-deployments@v1` | Prune Deployments history for a ref (`replace` / `purge`) |
| `dytsou/fastAPI-docs-pages@v1` | Alias of `build-site` |

### Basic Usage (`build-site`)

```yaml
- uses: dytsou/fastAPI-docs-pages/build-site@v1
  with:
    openapi-path: ./openapi.json
    out: _site
    title: My API
```

## Deployment

### Prerequisites

1. **Pages source** set to GitHub Actions on the consumer repository
2. A command that can emit valid OpenAPI 3 JSON for any git ref you care about
3. Workflow permissions: `contents: read`, `pages: write`, `id-token: write`, and `pull-requests: write` (for PR body links)

### Incremental publishes

GitHub Pages replaces the whole site on every deploy. This workflow still does that, but each event only **rebuilds the paths it needs**, then merges them into the previous site. Concurrent runs wait in line instead of showing **Cancelled**:

| Event | What updates |
| ----- | ------------ |
| PR opened / synchronize / reopened | That PR’s `pr-preview/pr-<n>/` only |
| Push to the default branch | Main docs only (open PR previews kept) |
| PR closed | Removes that PR’s preview tree |
| `workflow_dispatch` | Full rebuild of main + all open same-repo PR previews |

If no prior Pages artifact is available (first deploy, or expired artifact), that run falls back to a full assemble.

### Concurrent publishes

Runs go through a two-stage pipeline, first in, first out. While one run deploys, the next one builds:

| Job | Concurrency group | Why one at a time |
| --- | ----------------- | ----------------- |
| `build` | `api-docs-pages-build` | Each build merges into the previous run's site |
| `deploy` | `api-docs-pages-deploy` | GitHub Pages replaces the whole site |

The groups cover every caller workflow in the repository. A waiting job is **Pending** and does not use a runner. Both groups set `queue: max`, so up to 100 jobs can wait in each group. GitHub cancels jobs beyond 100.

### Deployments history

After each successful Pages deploy, the reusable workflow calls
`upsert-deployments` so the GitHub Deployments UI does not accumulate cards
for the same ref:

- **push / `workflow_dispatch` / PR open / sync:** `mode: replace` — keep the
  newest `github-pages` deployment for that branch; delete older ones for the
  same ref
- **PR closed:** `mode: purge` — delete all `github-pages` deployments for
  that PR head branch only; default branch is protected via `protect-ref`

Other refs (including open PRs and `main`) are left untouched. API failures are
soft-failed so docs publish stays green. Job permission used: `deployments: write`
(set inside `publish.yml`; callers using only the reusable workflow need no
extra top-level deployments permission).

### Local smoke (this repository)

```bash
bash tests/smoke.sh
```

## Support

If something is not working:

- Confirm Pages source is **GitHub Actions** and the `github-pages` environment allowed the deploy
- Check that `export-command` writes `openapi-path` inside each worktree (see [Export contract](#export-contract))
- Open an [issue](https://github.com/dytsou/fastAPI-docs-pages/issues) with the failing workflow run URL (redact secrets)

### When things go wrong


| What you see | Likely cause |
| ------------ | ------------ |
| Build skipped on a PR | Fork / cross-repository PR (not supported in v1) |
| Build or deploy job stays **Pending** | Another publish is in that stage (expected, see [Concurrent publishes](#concurrent-publishes)) |
| `export-command did not write …` | Path mismatch between `openapi-path` and where the command writes |
| Empty / broken Swagger UI | Invalid OpenAPI JSON from the export step |
| PR body unchanged | Job lacks `pull-requests: write`, or body already matches |
| Preview missing after many PRs | Re-run with `workflow_dispatch` for a full rebuild |

## Contributing

Contributions welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md). Star the repo, [open issues](https://github.com/dytsou/fastAPI-docs-pages/issues), or send PRs.

## Important Notes

> [!IMPORTANT]
> **Fork PRs are skipped.** Preview publish and PR body updates run only when `head.repo` is this repository.

> [!WARNING]
> Swagger **Try it out** is disabled on the static site. Pages hosts documentation only; it does not proxy your live API.

## License

This project is open source and available under the [MIT License](LICENSE).

# Ops Deep-Dive: CI/CD Patterns, Docker, Deployment & IaC

> Deep-dive reference. Loaded on demand for copy-ready CI/CD templates, Docker patterns, deployment configs, and IaC examples.

## GitHub Actions Patterns

### Standard CI Pipeline

```yaml
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
      - uses: astral-sh/setup-uv@36300bab3f61b84e19f32b6bd26b7897f3c7e951  # v10.4.2
      - uses: actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065  # v5.6.0
        with:
          python-version: "3.11"
      - run: uv sync --frozen
      - run: uvx ruff check .
      - run: uvx ruff format --check .

  test:
    runs-on: ubuntu-latest
    needs: lint
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
      - uses: astral-sh/setup-uv@36300bab3f61b84e19f32b6bd26b7897f3c7e951  # v10.4.2
      - uses: actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065  # v5.6.0
        with:
          python-version: "3.11"
      - run: uv sync --frozen
      - run: uv run pytest --cov --cov-report=xml
      - uses: codecov/codecov-action@b9fd7d16f6d7d1b5d2bec1a2887e65ceed900238  # v4.6.0

  security:
    runs-on: ubuntu-latest
    needs: lint
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
      - run: uvx pip-audit
```

### Reusable Workflow Pattern

```yaml
# .github/workflows/reusable-deploy.yml
on:
  workflow_call:
    inputs:
      environment:
        required: true
        type: string

permissions:
  contents: read
  id-token: write  # OIDC sign-in to Azure; no stored client secret. The caller must grant it too.

jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: ${{ inputs.environment }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
      - uses: azure/login@514eba5804f0f7e4d1ff10eb33856fe14bc5f3f2  # v2.3.2
        with:
          client-id: ${{ vars.AZURE_CLIENT_ID }}
          tenant-id: ${{ vars.AZURE_TENANT_ID }}
          subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}
      - run: ./deploy.sh ${{ inputs.environment }}
```

### Matrix Strategy

```yaml
strategy:
  matrix:
    python-version: ["3.10", "3.11", "3.12"]
    os: [ubuntu-latest, windows-latest]
  fail-fast: false
```

### Caching

```yaml
- uses: actions/cache@0057852bfaa89a56745cba8c7296529d2fc39830  # v4.3.0
  with:
    path: ~/.cache/pip
    key: ${{ runner.os }}-pip-${{ hashFiles('**/requirements*.txt') }}
    restore-keys: ${{ runner.os }}-pip-
```

### PR Automation

```yaml
# Auto-label PRs by path
- uses: actions/labeler@8558fd74291d67161a8a78ce36a881fa63b766a9  # v5.0.0
  with:
    repo-token: ${{ secrets.GITHUB_TOKEN }}
# Use CODEOWNERS and branch protection rules for enforcement
```

## Docker Patterns

### Python Dockerfile

```dockerfile
FROM python:3.11-slim AS builder
WORKDIR /app
COPY pyproject.toml poetry.lock ./
RUN pip install poetry && poetry export -f requirements.txt -o requirements.txt

FROM python:3.11-slim
WORKDIR /app
COPY --from=builder /app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY src/ ./src/
USER nonroot
ENTRYPOINT ["python", "-m", "src.main"]
```

### Best Practices

- Multi-stage builds to minimize image size
- Pin base image versions (not just `latest`)
- Non-root user in production
- `.dockerignore` for build context optimization
- Health checks for orchestrated deployments

## Deployment Patterns

### Databricks Asset Bundles

```yaml
# databricks.yml
bundle:
  name: my-pipeline

environments:
  dev:
    workspace:
      host: https://adb-xxx.azuredatabricks.net
    resources:
      jobs:
        etl_daily:
          name: "[dev] ETL Daily"
          tasks:
            - task_key: bronze_ingest
              spark_python_task:
                python_file: src/bronze/ingest.py
```

### Databricks Release Practices

- Keep all job configuration in code with Databricks Asset Bundles; do not create or manage jobs manually in the UI.
- Promote with `databricks bundle deploy --target <env>`.
- Apply cluster policies for cost control.
- Use Unity Catalog for data governance in deployed pipelines.

### Azure Deployment

- Use `azure/login@v2` with OIDC (federated credentials), not service principal secrets
- Environment-specific configs via GitHub Environments
- Deployment slots for zero-downtime (staging -> production swap)

### Rollback Strategy

- Immutable artifacts: every build produces a versioned, unchangeable artifact
- Blue-green or canary for stateless services
- Database migrations: forward-only with backward compatibility
- Rollback plan documented BEFORE deployment, not after failure

## Release Management

### Semantic Versioning

- `MAJOR.MINOR.PATCH` (e.g., 2.1.3)
- MAJOR: breaking changes; MINOR: new features (backward compatible); PATCH: bug fixes only
- Pre-release: `1.0.0-rc.1`, `1.0.0-beta.2`
- Breaking changes require a MAJOR bump; no exceptions.

### Changelog Template

```markdown
## [1.2.0] - YYYY-MM-DD

### Added
- Feature X for improved Y (#123)

### Changed
- Refactored Z for better performance (#124)

### Fixed
- Bug in W that caused Q (#125)

### Deprecated
- Feature X is deprecated; use Y instead (#127)

### Removed
- Removed obsolete component Z (#128)

### Security
- Updated dependency A to patch CVE-YYYY-XXXX (#126)
```

### Release Checklist

- [ ] All CI checks pass on release branch
- [ ] Changelog updated
- [ ] Version bumped in pyproject.toml / package.json
- [ ] Security scan clean
- [ ] Staging deployment tested
- [ ] Rollback plan documented
- [ ] Tag created and pushed

## Infrastructure as Code

### Principles

- Everything in version control
- Idempotent: running twice produces same result
- Environment parity: dev/staging/prod from same templates
- Secrets via vault references, never in templates

### Terraform Patterns

```hcl
module "storage" {
  source      = "./modules/storage"
  environment = var.environment
  location    = var.location
}

terraform {
  backend "azurerm" {
    resource_group_name  = "tfstate-rg"
    storage_account_name = "tfstatesa"
    container_name       = "tfstate"
    key                  = "prod.terraform.tfstate"
  }
}
```
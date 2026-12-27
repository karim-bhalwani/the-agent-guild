# Release Pipeline Template

Use this GitHub Actions example as a starting point. Enable pytest only when the repository uses pytest. Enable coverage only when the repository has a configured coverage plugin and threshold. Replace or add steps for the target repository's actual test runners and validation commands. Replace `./scripts/build-release.sh` with the repository's build command, and ensure it writes the complete deployable package to `dist/`, including configuration needed by deploy commands. Staging and production consume the uploaded artifact without checking out or rebuilding source.

```yaml
name: CI/CD Pipeline
permissions:
  contents: read

on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  lint-and-type-check:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4
      - uses: astral-sh/setup-uv@d0cc045d04ccac9d8b7881df0226f9e82c39688e # v6.8.0
      - uses: actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065 # v5
        with:
          python-version: "3.11"
      - run: uv sync --frozen
      - run: uvx ruff check .
      - run: uvx ty check .

  test:
    runs-on: ubuntu-latest
    needs: lint-and-type-check
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4
      - uses: astral-sh/setup-uv@d0cc045d04ccac9d8b7881df0226f9e82c39688e # v6.8.0
      - uses: actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065 # v5
        with:
          python-version: "3.11"
      - run: uv sync --frozen
      - name: Run pytest when enabled by the repository
        if: ${{ vars.PYTEST_ENABLED == 'true' }}
        env:
          COVERAGE_ENABLED: ${{ vars.COVERAGE_ENABLED }}
          COVERAGE_THRESHOLD: ${{ vars.COVERAGE_THRESHOLD }}
        run: |
          if [ "$COVERAGE_ENABLED" = "true" ]; then
            uv run pytest --cov=. --cov-report=xml --cov-fail-under="$COVERAGE_THRESHOLD"
          else
            uv run pytest
          fi

  build-artifact:
    needs: [lint-and-type-check, test]
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4
      - run: ./scripts/build-release.sh # Replace with the repository's build command
      - uses: actions/upload-artifact@b7c566a772e6b6bfb58ed0dc250532a479d7789f  # v6.0.0
        with:
          name: release-artifact
          path: dist/
          if-no-files-found: error

  security-scan:
    runs-on: ubuntu-latest
    needs: test
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4
        with:
          fetch-depth: 0
      - run: uvx pip-audit
      - uses: gitleaks/gitleaks-action@ff98106e4c7b2bc287b24eaf42907196329070c7 # v2
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}

  deploy-staging:
    runs-on: ubuntu-latest
    needs: [security-scan, build-artifact]
    if: github.ref == 'refs/heads/main'
    environment: staging
    timeout-minutes: 20
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: actions/download-artifact@018cc2cf5baa6db3ef3c5f8a56943fffe632ef53  # v6.0.0
        with:
          name: release-artifact
          path: .
      - uses: databricks/setup-cli@fd84cdb63e22900ca8c4d6055792f7ead9d6e5fb # v1.29.0
      - run: databricks bundle deploy --target staging
        env:
          DATABRICKS_HOST: ${{ vars.DATABRICKS_HOST_STAGING }}
          DATABRICKS_CLIENT_ID: ${{ vars.DATABRICKS_CLIENT_ID_STAGING }}
          DATABRICKS_AUTH_TYPE: github-oidc

  deploy-production:
    runs-on: ubuntu-latest
    needs: [deploy-staging, build-artifact]
    environment: production
    timeout-minutes: 20
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: actions/download-artifact@018cc2cf5baa6db3ef3c5f8a56943fffe632ef53  # v6.0.0
        with:
          name: release-artifact
          path: .
      - uses: databricks/setup-cli@fd84cdb63e22900ca8c4d6055792f7ead9d6e5fb # v1.29.0
      - run: databricks bundle deploy --target prod
        env:
          DATABRICKS_HOST: ${{ vars.DATABRICKS_HOST_PROD }}
          DATABRICKS_CLIENT_ID: ${{ vars.DATABRICKS_CLIENT_ID_PROD }}
          DATABRICKS_AUTH_TYPE: github-oidc
```

Configure the repository or organization to use GitHub Actions OIDC for workload identity; do not add Databricks client secrets. Configure the GitHub `production` environment with required reviewers, a restricted deployment branch/tag policy, and approval expiration appropriate to the release policy. Confirm the exact Databricks CLI/OIDC integration supported by the target platform before using this template, because OIDC provider mappings are environment-specific.

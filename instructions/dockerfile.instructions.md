---
name: "Dockerfile and Compose Standards"
description: "Container image and Compose conventions: multi-stage builds, pinned bases, non-root users and no secrets in layers. Use when writing or editing Dockerfiles or Compose files."
applyTo: "**/Dockerfile, **/Dockerfile.*, **/*.dockerfile, **/compose.yaml, **/compose.yml, **/docker-compose*.yml, **/docker-compose*.yaml"
version: "2.0.3"
updated: "29-December-2026"
---

# Dockerfile and Compose Standards

Defaults for any project. If the project's build conventions differ, follow the project.

## Images

- Use multi-stage builds; ship a minimal final stage (slim or distroless) with only runtime artifacts.
- Pin base images to a version tag, and to a digest for release builds. Never use `latest`.
- Run the final stage as a non-root `USER`.
- Copy dependency manifests and install dependencies before copying source, so layers cache well.
- Combine `apt-get update` and `apt-get install --no-install-recommends` in one `RUN` and remove `/var/lib/apt/lists/*`.
- Python: install with `uv sync --frozen --no-dev`. Node: install with `npm ci`.
- Use exec-form `CMD ["app"]` and `ENTRYPOINT` so signals reach the process.
- Add a `HEALTHCHECK` for long-running services.

## Secrets and Context

- Never `COPY` secrets or pass them via `ARG` or `ENV`. Use BuildKit `RUN --mount=type=secret`.
- Maintain a `.dockerignore` that excludes `.git`, `.env`, `.venv`, `node_modules` and build output.

## Compose

- Name the file `compose.yaml` and omit the obsolete top-level `version:` key.
- Load configuration with `env_file` and keep real values out of git; use named volumes for persistent data.

## Linting

- Lint Dockerfiles with `hadolint` and scan built images (for example `docker scout` or `trivy`) before release.

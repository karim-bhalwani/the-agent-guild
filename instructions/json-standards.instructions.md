---
name: "JSON / JSONC Standards"
description: "JSON and JSONC conventions: JSONC comment rules, schema declarations, deterministic key order, value interoperability, JSONL logs, and secret handling."
applyTo: "**/*.json, **/*.jsonc"
version: "2.0.3"
updated: "29-December-2026"
---

# JSON / JSONC Standards

## Formatting

- Follow the repo's formatter and `.editorconfig` (default: 2-space indentation, terminal newline).
- No trailing commas in strict `.json`. In `.jsonc`, trailing commas are allowed only if the tool that reads the file explicitly documents support for them (e.g., VS Code `settings.json`). When unsure, omit trailing commas.
- Keep object keys unique. Duplicate keys parse inconsistently across tools.

## Schemas

- Hand-edited config files (e.g., VS Code settings, `mcp.json`) should declare a `$schema` when one exists.
- Write new JSON Schemas against draft 2020-12 (`"$schema": "https://json-schema.org/draft/2020-12/schema"`). Set `additionalProperties: false` where strict validation is wanted.
- Validate generated artifacts against a schema when the repo provides one; do not emit artifacts the consumer cannot validate.
- Keep key order deterministic: place `$schema` first (if present), then keep the existing order of remaining keys. Do not alphabetize or otherwise reorder existing keys; configure your formatter to preserve key order on save.

## Comments

- Strict `.json` data files: no comments. Use a sibling `.md` file for documentation.
- JSONC files: line (`//`) and block (`/* */`) comments are allowed in `.jsonc` and in `.json` files whose tool documents JSONC (for example `tsconfig.json`, `.vscode/*.json`, `devcontainer.json`). Prefer line comments above the key they describe.

## Values

- Timestamps as RFC 3339 strings with `Z` or an offset (`"2026-07-01T12:00:00Z"`); do not invent custom formats.
- For consumers that represent JSON numbers as IEEE 754 binary64, encode integers outside `[-(2^53 - 1), 2^53 - 1]` as strings or use a lossless numeric representation.
- File paths use forward slashes (`/`) even on Windows for cross-platform compatibility.
- Never hand-edit lockfiles (`package-lock.json`, `pnpm-lock.yaml`, `uv.lock`). Regenerate them with the package manager.

## JSONL (structured logs)

- One complete JSON object per line, compact (no internal whitespace), no trailing newline inside the object.
- Include a timestamp and an event name in every record. Follow the repo's log schema for other fields.
- Never embed multi-line strings; escape `\n` or move to a side file.

## Security

- Never commit secrets, tokens, or API keys in JSON. Where the consuming tool expands variables (for example `"${VAR_NAME}"` in `mcp.json`), reference env vars and document them in the adjacent README; otherwise load secrets at runtime.

---
name: "YAML Coding Standards"
description: "YAML conventions: no tabs, yamllint, YAML 1.1 versus 1.2 scalar quoting, anchor caveats, schema comments, secrets, and block scalars."
applyTo: "**/*.yaml, **/*.yml"
version: "2.0.3"
updated: "29-December-2026"
---

# YAML Coding Standards

## YAML Style

- Follow the repo's `.yamllint` config and run `yamllint` on changed files when available (default: 2-space indentation).
- Never use tabs; they are invalid for YAML indentation. If indentation is inconsistent, ask before reformatting the whole file.
- Use anchors (`&anchor`) and aliases (`*anchor`) to reduce duplication only when the consuming tool supports them; not all consumers do. Prefer explicit duplication when the repeated block spans fewer than 3 keys.
- Prefer block style over flow style (`{...}`, `[...]`) for long or nested structures.
- Add a `# yaml-language-server: $schema=<url>` comment when a schema exists and the file has no other schema association.

## Type Safety

- **Quote ambiguous scalars**: YAML 1.1 parsers (PyYAML and many tools) read values that YAML 1.2 treats as strings as other types. Quote them so both versions agree.
  - Boolean-like words: `"yes"`, `"no"`, `"on"`, `"off"`, `"y"`, `"n"` are booleans in YAML 1.1. Quote `"true"`/`"false"` when the value must be a string.
  - Strings that spell `null` or `~`: use `"null"` or `"~"` (quoted) when the intended value is the string, not a null.
  - Version numbers and numeric strings: quote values such as `"1.0"` and `"08"` when they must remain strings.
- Use bare `null` (unquoted) for explicit null values; this is a genuine YAML null, not a string. Do not use `~` as a null token. If the intended value is the string `"null"`, quote it.

## Multi-line Strings

- Use `|` (literal block scalar) to preserve newlines - for scripts, SQL, or structured text.
- Use `>` (folded block scalar) to collapse newlines into spaces - for long prose descriptions.

## Security

- Never store secrets in YAML. Reference environment variables or the platform's secret store.

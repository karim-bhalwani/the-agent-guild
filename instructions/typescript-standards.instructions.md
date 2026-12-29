---
name: "TypeScript / JavaScript Coding Standards"
description: "TypeScript-first conventions: strict mode, explicit types at boundaries, ES modules, schema-validated input, async/await with timeouts, and current Node.js LTS targets."
applyTo: "**/*.ts, **/*.tsx, **/*.js, **/*.jsx, **/*.mjs, **/*.cjs"
version: "2.0.3"
updated: "29-December-2026"
---

# TypeScript / JavaScript Coding Standards

## Language & Tooling

- Default to TypeScript. New `.js` files only when interop or tooling requires it.
- Target the current Node.js Active LTS, or the project's `engines` / `.nvmrc`, and modern evergreen browsers. Use ES modules (`import`/`export`).
- Enable `strict: true`, `noUncheckedIndexedAccess: true`, `noImplicitOverride: true`, and `verbatimModuleSyntax: true` in `tsconfig.json`.
- Use the project's formatter and linter (Prettier and ESLint flat config `eslint.config.js` with `typescript-eslint`). Never hand-format; formatting and naming style come from the project config.

## Types

- Explicit types at module boundaries (exported functions, public class methods, API handlers).
- Use `import type` for type-only imports.
- Prefer `type` for unions/aliases, `interface` for object shapes that may be extended.
- Use `unknown` and narrow instead of `any` or non-null assertions (`!`).
- Prefer `satisfies` over type assertions (`as`) to check a value against a type.
- Validate untrusted input (HTTP bodies, files, env, LLM output) at the boundary with a schema library (Zod or Valibot), not `as` casts.
- Use discriminated unions for state machines; do not use string status fields without a tag literal.

## Async & Errors

- Use `async`/`await` for all asynchronous code. The only permitted use of `.then()` is a single `.then()`/`.catch()` call on a fire-and-forget promise where no value is consumed; never chain more than one.
- Wrap external I/O in try/catch; rethrow domain errors, never swallow.
- Use typed error classes (`class FooError extends Error`) over string codes, and preserve the original error with `new FooError(msg, { cause })`.
- Give every network call a timeout (`fetch(url, { signal: AbortSignal.timeout(10_000) })`).
- In services, write structured JSON logs to stdout with a request or trace ID. Do not log personal data, tokens or request bodies.
- Never assign untrusted, API or model text to `innerHTML`; use `textContent`, or sanitize first.
- **Code that calls a model, embedding or vector search**: also follow [llm-apps](llm-apps.instructions.md), whatever the file is called.
- Read and validate environment variables once at startup into a typed config object; do not scatter `process.env.X!` through the code.

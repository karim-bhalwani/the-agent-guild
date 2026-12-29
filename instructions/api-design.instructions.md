---
name: "HTTP API Design Standards"
description: "HTTP API and OpenAPI conventions: resource naming, RFC 9110 status codes, RFC 9457 problem details, pagination and security. Use when designing API routes or editing OpenAPI documents."
applyTo: "**/openapi*.yaml, **/openapi*.yml, **/openapi*.json, **/*.openapi.yaml, **/*.openapi.json, **/routes/**/*.py, **/api/**/*.py, **/api/**/*.ts"
version: "2.0.3"
updated: "29-December-2026"
---

# HTTP API Design Standards

Defaults for any HTTP API. If the project's API guidelines differ, follow the project.

## Resources and Methods

- Name resources with plural nouns (`/orders/{orderId}`); express actions through HTTP methods, not verbs in paths.
- Return RFC 9110 status codes: 200, 201 with `Location`, 204, 400 for malformed input, 401, 403, 404, 409, 422 for validation failures, 429 with `Retry-After`.
- Make PUT and DELETE idempotent; accept an `Idempotency-Key` header on POST operations that clients retry.
- Paginate every list endpoint (cursor-based preferred) and document the maximum page size.
- Version consistently (URL path or header) and never break existing clients within a version.

## Errors

- Return errors as `application/problem+json` per RFC 9457 with `type`, `title`, `status`, `detail` and `instance`.
- Never leak stack traces, SQL or internal hostnames in error bodies.

## Azure and Zero Trust

- For Azure-hosted APIs, authenticate and authorize each request, apply least privilege, and never treat network location or private connectivity as caller identity. Follow [Microsoft Zero Trust development guidance](https://learn.microsoft.com/security/zero-trust/develop/overview).
- Use Microsoft Entra ID with OAuth 2.0 or OpenID Connect for caller identity. When using Azure API Management, validate caller tokens at the gateway; do not treat subscription keys as user or application identity. See [API Management security guidance](https://learn.microsoft.com/azure/api-management/secure-api-management).
- For API-to-Azure-service calls, use managed identity and least-privilege RBAC where supported. For Microsoft Foundry or Azure OpenAI, keep provider credentials server-side and use Entra ID in production where supported; do not expose keys in API schemas or client responses. See [Microsoft Foundry authentication guidance](https://learn.microsoft.com/azure/foundry/concepts/authentication-authorization-foundry).

## OpenAPI Versioning

- Use the current OpenAPI specification supported by the repository's tooling. Prefer the latest version when supported; document compatibility constraints when retaining an older version. See the [OpenAPI Specification](https://spec.openapis.org/oas/latest.html).
- Express nullability as `type: [string, "null"]`, not `nullable`.
- Give every operation a unique `operationId`, and document every response, including errors, with a schema and example.
- Reuse shared schemas, parameters and responses through `components`.
- Declare `securitySchemes` (OAuth2 or OpenID Connect with Entra ID); never accept secrets in query strings.
- Lint the document with Spectral before committing.

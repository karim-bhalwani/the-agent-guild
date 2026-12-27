# Web App: Front End, Back End, Sign-in, and Logs

Defaults for a user-facing app in any framework. If the project's spec or conventions differ, follow the project. System choices, such as service boundaries and the identity provider, come from the spec or `architect`.

## Prototype or production

A rapid UI framework such as Streamlit or Gradio is fine for a prototype, a demo, or a small internal tool. Keep business logic in plain modules that do not import the UI framework, so a real front end can replace it later.

Before a prototype gets real users or real data, it needs everything in this file. Say so when the user asks to "just deploy" one.

## Structure

| Layer | Owns | Must not |
| --- | --- | --- |
| Front end | Display, input, and client state | Hold secrets, decide access, or call models and databases directly |
| API | Sign-in checks, validation, rate limits, and mapping | Contain business rules |
| Services | Business rules and workflows | Know about HTTP or the UI |
| Adapters | Databases, model providers, storage, and search | Leak SDK types upward |

- Define the API contract first, for example with OpenAPI, and generate or check client types from it.
- Validate settings once at startup and stop when a required one is missing.
- Create SDK clients once and reuse them. Give each outside call a timeout.
- Move work that outlasts a request to a job. Return `202` with a status URL, and make the job safe to run twice.
- Stream long model answers, and support cancel.

## Sign-in and access

Plan sign-in in the first version. Adding it later changes the API, the data model, and the tests.

1. **Use the organization's identity provider** through OpenID Connect, with a maintained library. Do not build password storage or token checks by hand.
2. **Browser apps:** prefer a back end that signs the user in and keeps tokens on the server, with an `HttpOnly`, `Secure`, `SameSite` session cookie and CSRF protection. When the browser must hold tokens, use authorization code flow with PKCE and keep them in memory.
3. **Every API request:** validate signature, issuer, audience, lifetime, and tenant. Then check the scope or role. Return `401` for a missing or bad token and `403` for a missing permission.
4. **Every record:** check that this user may read or change this item. A valid token is not enough. Filter lists, search, and exports the same way.
5. **Deny by default.** Require sign-in for the whole app and list the public routes, such as health checks. A platform sign-in feature in front of the app identifies the user; the app still decides what they may do.
6. **Use the token's stable user ID** (for Microsoft Entra ID, `oid` with `tid`), not an email address, as the key for user data.
7. **Local development:** when a fake user is needed, make startup fail if that setting is on outside development.

Test these at least: no token, expired token, wrong audience, missing role, and another user's record.

## Input, output, and uploads

- Validate every input with a schema. Limit body size, list length, and text length.
- Check an upload by its content, not only by its name or declared type. Limit the size while reading. Store it outside the web root under a generated name, and scan it when policy requires.
- When the server fetches a URL that a user supplied, allow only approved hosts and block private and metadata addresses, also after redirects.
- Show user, API, and model text as text. Sanitize when HTML is required.
- Allow named CORS origins only. Never combine a wildcard with credentials.
- Return a safe message and a request ID on errors. Keep exception text, stack traces, and prompts out of responses.

## Logs, traces, and metrics

Keep the app independent of the tool. Write structured JSON to stdout, and use OpenTelemetry for traces and metrics. The platform then sends them to Splunk, Azure Monitor, or another tool through configuration.

| Record | Do not record |
| --- | --- |
| Time, level, service, version, environment | Passwords, tokens, cookies, keys |
| Request or trace ID, route, status, duration | Request and response bodies |
| Error type and code | Personal, health, or financial data |
| Sign-in failures, denied access, admin actions | Prompts, answers, or document text by default |
| Opaque user ID, when policy allows | Email addresses and names |

- Create or accept a trace ID at the edge, and pass it to every service, job, and outside call.
- Validate an ID that came from outside, and strip line breaks from logged input.
- Log an error once, where it is handled. Use levels consistently, so that an error means someone should look.
- Alert on what users feel, such as error rate, latency, and failed jobs, and link each alert to a short runbook.
- Redaction depends on the data. When its classification or a regulation requires it, redact before the data reaches logs, traces, caches, or a model, and test that it does.

## Health and shutdown

- **Liveness** says the process works. Do not check outside services in it, or one outage restarts every copy.
- **Readiness** says this copy can take traffic. Keep it fast, and do not call a paid model from it.
- **Startup** protects slow starts, such as loading a local model.
- On a stop signal, stop taking work, finish or hand back running requests, and flush telemetry.
- Keep sessions, uploads, and job state out of process memory, so that a second copy works.

## Done when

- [ ] Sign-in and access tests pass, including the denied cases
- [ ] No secret or model credential reaches the browser
- [ ] One request can be followed by its ID from the front end to the last service
- [ ] A test proves that sensitive values stay out of logs
- [ ] Loading, empty, error, and signed-out states exist and work with a keyboard
- [ ] Two copies can run at once

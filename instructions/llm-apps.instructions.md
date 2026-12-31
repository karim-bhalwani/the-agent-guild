---
name: "LLM Application Standards"
description: "Secure, testable LLM application code and prompt files aligned with the current OWASP Top 10 for LLM Applications. Use when writing prompts, evals, RAG pipelines or agent code."
applyTo: "**/*.prompt.md, **/*.prompty, **/prompts/**, **/evals/**, **/rag/**, **/llm/**, **/retrieval/**, **/embeddings/**, **/chunking/**, **/enrichment/**, **/agents/**/*.py, **/agents/**/*.ts, **/*llm*.py, **/*llm*.ts, **/*openai*.py, **/*openai*.ts, **/*prompt*.py, **/*prompt*.ts, **/*prompt*.yaml, **/*embedding*.py, **/*embedding*.ts, **/*retriev*.py, **/*retriev*.ts"
version: "2.0.4"
updated: "31-December-2026"
---

# LLM Application Standards

Defaults for any LLM project. If the project's architecture docs differ, follow the project.

## Security (OWASP Top 10 for LLM Applications)

- Map controls to the current published OWASP Top 10 for LLM Applications edition. The 2026 edition is current as of this instruction's update; do not carry category numbers forward between editions. See the [OWASP Top 10 for LLM Applications](https://genai.owasp.org/top-10-for-llm-applications-2026/).
- Treat user input, retrieved documents and tool results as untrusted. Separate instructions from data with clear delimiters; never concatenate user text into the system message.
- Validate model output before it reaches SQL, shell, HTML, file paths or tool calls.
- Never run model-written code inside the application process. A blocklist or trimmed builtins is not a sandbox. Use an isolated service or container with no credentials, no network by default, and CPU, memory and time limits.
- Keep secrets, keys and internal URLs out of prompts; assume system prompts can leak.
- Give tools and agents least privilege, and require human approval before destructive or irreversible tool calls.
- For RAG, filter retrieval by the caller's permissions before ranking, and return citations for grounded claims.
- Authenticate to Azure OpenAI and Microsoft Foundry with Microsoft Entra ID; use managed identities and least-privilege RBAC for Azure-hosted workloads where supported. Reserve API keys for local prototyping; load unavoidable secrets from environment variables or Key Vault, and never expose them to clients.

## Reliability and Cost

- Request structured output with a JSON Schema, Pydantic or Zod model and validate every response; handle refusals and truncation explicitly.
- Set `max_tokens` (or the model's output-token limit), request timeouts, retries with exponential backoff on timeouts, connection errors, 429 and 5xx only, and per-user rate limits. Never retry 400, 401 or 403. Do not wrap a second retry loop around an SDK that already retries.
- Pin the model name, version and deployment in config, never inline in code.

## Prompts and Evals

- Store prompts as versioned files, not string literals scattered through code.
- Run the prompt's eval set on every prompt or model change and compare against the previous baseline before merging.
- Log metadata by default: request ID, model and deployment, token usage, latency, finish reason, and error type. Record prompt or response content only when the project approves it, with access control and retention; never log secrets.
- When the data classification or a regulation requires redaction, redact before the data reaches a model, log, trace, or cache. Tracing decorators record function inputs and outputs, so they count as a log.

## Further Depth

- Load the `llm-app-patterns` skill for RAG, Azure AI Search, agent and eval design, and `owasp-security-assessment` for threat modeling.

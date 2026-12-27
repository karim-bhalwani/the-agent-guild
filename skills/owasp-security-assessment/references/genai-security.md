# GenAI / LLM Security Reference

**Source**: OWASP Top 10 for LLM Applications 2026. Its official landing page and category pages are published; its downloadable guide still links to the 2025 guide. See `taxonomy.md` for version/status.

Load this file when the target has LLM API calls, prompt templates, RAG pipelines, or vector database interactions.

## Quick Reference

| ID | Risk | Key Mitigation |
| --- | --- | --- |
| LLM01 | Prompt Injection | Separate instructions from untrusted input; authorize resulting actions. |
| LLM02 | Sensitive Information Disclosure | Minimize sensitive context; enforce access controls and test for disclosure. |
| LLM03 | Excessive Agency | Limit tool functionality, permissions, and autonomy. |
| LLM04 | Supply Chain | Verify provenance; pin dependencies and model artifacts. |
| LLM05 | Data and Model Poisoning | Validate data sources and test model integrity. |
| LLM06 | Unbounded Consumption | Set token and cost budgets, hard limits, and circuit breakers. |
| LLM07 | Misinformation | Ground claims, cite sources, and review high-impact outputs. |
| LLM08 | Hidden Context Exposure | Keep secrets out of hidden context; do not rely on prompt secrecy for security. |
| LLM09 | Vector and Embedding Weaknesses | Enforce tenant access before retrieval; test similarity-search boundaries. |
| LLM10 | Improper Output Handling | Validate and encode model output before downstream use. |

## Per-Risk Detection and Controls

### LLM01: Prompt Injection

Direct (user crafts malicious prompt) and indirect (external content carries hidden instructions).

- **Evidence to collect**: instruction/data separation, privilege scoping of tool credentials, output validation, and adversarial test artifacts. Do not execute live injection tests.
- **MITRE ATLAS**: AML.T0051.000/001 (direct/indirect injection), AML.T0054 (jailbreak injection).
- **Attack scenarios to consider**: role-override phrasing, hidden instructions in summarized documents, payload splitting across turns, encoding bypass, and multimodal instruction embedding.
- Full check procedure: `checks/prompt-injection.md`.

### LLM02: Sensitive Information Disclosure

- **Evidence to collect**: sensitive data in prompts and retrieved context, output leakage tests, and access controls on user- or tenant-scoped retrieval.
- **MITRE ATLAS**: AML.T0024.x (training data extraction/inversion).

### LLM03: Excessive Agency

- **Evidence to collect**: tool functionality required for the task, permissions per tool, human approval for high-impact actions, autonomy and iteration limits, and audit logging.
- See `checks/tools.md` and `checks/permissions.md`.

### LLM04: Supply Chain

- **Evidence to collect**: dependency scan results, model and dataset provenance, signatures or hashes for artifacts, adapter sources, and an AI bill of materials.
- See `checks/supply-chain.md` and `checks/dependencies.md`.

### LLM05: Data and Model Poisoning

- **Evidence to collect**: training and retrieval data provenance, validation of data transformations, model integrity checks, and backdoor or robustness test results.
- **MITRE ATLAS**: AML.T0018 (backdoor ML model).

### LLM06: Unbounded Consumption

- **Evidence to collect**: input, context, and output token limits; hard spending caps; rate limits; per-agent operation limits; circuit breakers; and cost anomaly monitoring.

### LLM07: Misinformation

- **Evidence to collect**: grounding and citations, source freshness and coverage, uncertainty handling, and human review for high-impact decisions or actions.
- Distinguish unsupported output from its cause: prompt injection, poisoning, and supply-chain compromise belong to their respective risks.

### LLM08: Hidden Context Exposure

- **Evidence to collect**: secrets or sensitive policy in system/developer instructions, retrieved policy, tool schemas, or workflow context. Assume hidden context may be discovered; enforce authorization and policy in code rather than relying on prompt secrecy.

### LLM09: Vector and Embedding Weaknesses

- **Evidence to collect**: tenant and document access controls before similarity search, cross-tenant retrieval isolation, embedding and index provenance, and relevance-threshold behavior.
- Consider inference through result counts, scores, or timing, even when documents themselves are filtered from returned results.

### LLM10: Improper Output Handling

- **Evidence to collect**: whether model output is rendered, concatenated, or executed without context-specific encoding, parameterization, schema validation, or sandboxing. Check HTML, SQL, shell, file paths, URLs, and tool arguments.
- **MITRE ATLAS**: assess unsafe downstream execution in the context of the connected system and available privileges.

## Memory Security (Cross-Cutting With Agentic)

Evaluate memory controls as a coordinated family:

- Treat memory content as **untrusted input** on read-back (poisoning vector); see `checks/memory.md`.
- Validate content before storage and enforce size limits.
- Scope memory per user or project to prevent cross-tenant contamination.
- Audit memory reads and writes.

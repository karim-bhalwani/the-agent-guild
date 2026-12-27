# Check: Memory

**Purpose**: Verify agent memory (short- or long-term, including RAG stores) cannot be poisoned or leaked across users/sessions.

**When to use**: Any agent target with persistent memory, conversation history reuse, or a RAG/vector store.

**What to inspect**: whether stored memory content is treated as untrusted on read-back (not blindly trusted as instructions), sanitization applied before storage, per-user/per-project scoping, audit logging of memory reads/writes, document-level access control on vector stores.

**Evidence to collect**: the code path where memory is written and where it's read back into the agent's context; whether any sanitization or scoping check exists at either point.

**Common failure modes**: memory content read back and trusted as instructions (memory poisoning vector), no sanitization before storage, memory shared across users/tenants without scoping, no audit trail of memory access, vector store lacking document-level ACLs.

**Attack patterns**: memory/context poisoning for persistent behavioral corruption, cross-tenant memory leakage, RAG document injection.

**Validation strategy**: evaluate the four controls (untrusted-on-read, sanitize-on-write, scope, audit) as a family , scoping/auditing alone don't mitigate poisoning if sanitization is absent.

**OWASP mappings**: LLM09 Vector and Embedding Weaknesses; ASI06 Memory & Context Poisoning.

**Remediation guidance**: sanitize before storage (strip injected directives/executable patterns, cap size), scope memory per-user/project, treat all read-back memory as untrusted input, audit all memory reads/writes.

**False-positive considerations**: memory scoped to a single ephemeral session with no persistence beyond it.


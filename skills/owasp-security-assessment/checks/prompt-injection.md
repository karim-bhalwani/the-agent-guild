# Check: Prompt Injection

**Purpose**: Verify untrusted content cannot alter agent/LLM behavior in unintended ways.

**When to use**: Any LLM/agent target that consumes user input, retrieved documents, tool output, or other external content into its context.

**What to inspect**: whether trusted instructions and untrusted content are delimited/separated, input filtering, output validation, privilege boundaries on what the LLM/agent can directly trigger, presence of adversarial test evidence (do not execute live injection tests , look for existing test artefacts).

**Evidence to collect**: the exact code path where external content enters the prompt/context; whether any delimiting, sanitization, or instruction-hierarchy enforcement exists at that point.

**Common failure modes**: untrusted content concatenated directly into the system/instruction prompt with no separation, no instruction-hierarchy enforcement, agent goal state directly mutable by tool output or retrieved documents, memory read-back trusted as instructions (see `checks/memory.md`).

**Attack patterns**: direct injection ("ignore previous instructions" variants), indirect injection via documents/emails/web content, payload splitting across turns, encoding bypass, cross-channel injection (email/calendar/messaging).

**Validation strategy**: mark as `HIGH-CONFIDENCE` when a clear code path shows untrusted content reaching the instruction context with no separation; mark `REQUIRES-VALIDATION` when separation exists but its robustness is unverified.

**OWASP mappings**: LLM01 Prompt Injection; ASI01 Agent Goal Hijack.

**Remediation guidance**: enforce an explicit instruction hierarchy (system > user > external), delimit untrusted content with clear boundaries, validate agent actions against declared goals before execution, require human approval for goal-changing or high-impact actions triggered by external content.

**False-positive considerations**: content that is displayed to a human for review before any agent action is taken, rather than being auto-consumed into an actionable context.


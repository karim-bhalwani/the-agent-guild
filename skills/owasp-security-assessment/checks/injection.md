# Check: Injection

**Purpose**: Verify untrusted input cannot alter the structure of a command, query, or interpreter call.

**When to use**: Any code that builds SQL/NoSQL queries, shell commands, template strings, or deserializes input; also applies to LLM output consumed downstream (see `references/genai-security.md` LLM10).

**What to inspect**: string concatenation/formatting used to build queries or commands, use of parameterized queries/prepared statements/ORMs, shell invocation with user-controlled arguments, deserialization of untrusted data, template engines rendering untrusted input.

**Evidence to collect**: the exact query/command construction code; whether it uses parameter binding or string interpolation.

**Common failure modes**: string-concatenated SQL, `os.system`/`exec`/`eval` with user input, unsafe deserialization (pickle, unsanitized YAML), LLM output piped directly into a shell or query without validation.

**Attack patterns**: SQL/NoSQL injection, command injection, template injection, insecure deserialization, LLM-output-to-RCE chains.

**Validation strategy**: confirm parameter binding is actually used (not string-formatted "parameterization"); confirm any LLM-generated code is sandboxed before execution.

**OWASP mappings**: Injection (Top 10); LLM10 Improper Output Handling; ASI05 Unexpected Code Execution (agentic).

**Remediation guidance**: parameterized queries/ORMs, allowlist-based command construction, safe deserialization libraries, treat LLM output as untrusted input requiring the same validation as user input.

**False-positive considerations**: parameterized query builders that look like concatenation but bind values safely , verify against the actual library behavior before flagging.


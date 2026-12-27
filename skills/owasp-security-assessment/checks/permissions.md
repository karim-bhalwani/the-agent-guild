# Check: Permissions

**Purpose**: Verify every identity, tool, agent, or skill holds only the minimum permissions its stated purpose requires.

**When to use**: Any target with a declared or inferable permission/scope model (API scopes, tool `allowed-tools`, IAM roles, skill frontmatter permissions).

**What to inspect**: declared permission scope vs. actual usage, presence of wildcard/broad grants ("just in case"), separation of read vs. write vs. destructive/execute permissions, whether human approval gates exist for the most privileged operations.

**Evidence to collect**: the exact declared scope (quote it) and the specific capability it's used for in code; flag any grant broader than the demonstrated need.

**Common failure modes**: broad/wildcard permission grants, shell/execution access granted without a demonstrated need, no separation between read and destructive operations, no approval gate on the most privileged action available.

**Attack patterns**: privilege escalation via an over-permissioned component being compromised elsewhere in the chain (see `references/attack-patterns.md`).

**Validation strategy**: compare the granted scope against the component's stated purpose in its own documentation/description; a mismatch is a finding even without an active exploit.

**OWASP mappings**: LLM03 Excessive Agency; ASI02/ASI03 (tool/identity); relevant to `checks/authorization.md` at the API layer.

**Remediation guidance**: reduce grants to least privilege, split destructive capability behind an explicit approval gate, document why each granted permission is necessary.

**False-positive considerations**: a broad grant that is demonstrably necessary for the component's stated single purpose (e.g., a backup tool genuinely needing broad read access) , note the justification rather than flagging.


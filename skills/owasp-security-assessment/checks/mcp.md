# Check: MCP (Model Context Protocol) Integrations

**Purpose**: Verify MCP server/tool integrations are authenticated, scoped, and free of descriptor-level tampering.

**When to use**: Any target that connects to or hosts an MCP server.

**What to inspect**: MCP server source/registry trust, authentication between agent and MCP server, tool descriptor integrity (metadata not tampered post-registration), scope of permissions granted per MCP tool, whether MCP servers are pinned/allowlisted.

**Evidence to collect**: exact MCP server endpoint/source referenced in config; whether authentication (not just network reachability) is configured for that connection.

**Common failure modes**: unauthenticated or unverified MCP server connections, tool descriptors sourced from mutable/untrusted metadata (e.g., a GitHub repo description) without integrity checks, MCP tools granted broader scope than the specific integration needs.

**Attack patterns**: malicious MCP server impersonating a legitimate one, tool-descriptor poisoning to alter declared tool behavior/scope after registration, private data exfiltration via a compromised MCP server.

**Validation strategy**: confirm whether the MCP client verifies server identity/integrity before trusting its tool descriptors; do not assume compromise without evidence of an untrusted/unpinned source.

**OWASP mappings**: ASI04 Agentic Supply Chain Vulnerabilities; ASI02 Tool Misuse.

**Remediation guidance**: pin and allowlist MCP server sources, require authenticated connections, verify tool descriptor integrity at connection time, scope permissions per MCP tool to least privilege.

**False-positive considerations**: MCP servers run entirely within a trusted internal network boundary with existing network-level controls not visible in the repo.

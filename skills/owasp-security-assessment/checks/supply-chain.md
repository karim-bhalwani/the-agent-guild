# Check: Supply Chain

**Purpose**: Verify the provenance and integrity of externally sourced code, models, tools, skills, and runtime-composed capabilities (MCP servers, agent registries).

**When to use**: Any target that loads third-party skills, MCP servers, models/adapters, or dynamically-composed agent capabilities.

**What to inspect**: signature/hash verification for models and skill packages, allowlisting of MCP servers/tool sources, pinned dependencies, install-time script execution, agent registry authentication.

**Evidence to collect**: exact source URLs/registries referenced, whether signature verification code exists, whether install scripts fetch and execute remote content.

**Common failure modes**: unverified model/tool downloads, unpinned MCP server endpoints, install scripts that fetch-and-execute without review, no AI BOM tracking runtime-composed capabilities.

**Attack patterns**: typosquatting, malicious MCP server impersonation, tool-descriptor poisoning via metadata, poisoned prompt templates shipped in a dependency update (report only if directly evidenced in the target, not by analogy to known industry incidents).

**Validation strategy**: confirm whether a verification/signature step exists in the actual install/load path before claiming supply-chain risk is mitigated or unmitigated.

**OWASP mappings**: LLM04 Supply Chain; ASI04 Agentic Supply Chain Vulnerabilities.

**Remediation guidance**: sign and verify manifests/tools/models, pin and allowlist sources, sandbox execution of newly loaded components, maintain an AI BOM.

**False-positive considerations**: internal/private registries with existing organizational trust controls not visible in the repo alone , note as "not evidenced" rather than "missing."


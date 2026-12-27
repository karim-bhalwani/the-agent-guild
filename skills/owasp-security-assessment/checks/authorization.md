# Check: Authorization

**Purpose**: Verify that an authenticated identity is permitted to perform the specific requested action.

**When to use**: Any endpoint, tool, or agent capability that acts on behalf of a user or identity.

**What to inspect**: whether authorization is enforced server-side/tool-side (not just hidden in the UI or trusted to the agent's judgment), object-level access checks (IDOR), role/permission model, tool-boundary authorization for agents.

**Evidence to collect**: the exact code path that checks permission before executing an action; whether the check uses the authenticated identity or a client-supplied parameter.

**Common failure modes**: authorization decided client-side only, missing object-ownership check (IDOR), agent trusted to "decide" whether a user may perform an operation instead of the tool layer enforcing it, privilege check missing on a subset of routes/tools.

**Attack patterns**: IDOR, horizontal/vertical privilege escalation, confused deputy (agent acting with its own broad privilege on behalf of a lower-privileged user).

**Validation strategy**: trace a specific request/tool-call path from identity to the authorization decision point; confirm it uses the authenticated identity, not an agent's inferred intent.

**OWASP mappings**: Broken Access Control (Top 10); ASI03 (identity & privilege abuse) for agents.

**Remediation guidance**: enforce authorization at the tool/API boundary using the authenticated identity, not agent judgment; add object-level ownership checks; use `checks/permissions.md` for least-privilege scoping.

**False-positive considerations**: internal-only admin tools with no external exposure (still worth noting as residual risk, not dismissing).

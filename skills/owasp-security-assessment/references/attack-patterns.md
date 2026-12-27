# Attack-Chain Analysis

Do not evaluate OWASP categories only as isolated checklist items. Look for multi-stage attack paths where evidence supports linking them.

## Example Chain: Agent Data Exfiltration

```
Untrusted input
  → Prompt injection
  → Agent goal manipulation
  → Privileged tool invocation
  → Authorization failure
  → Sensitive data access
  → External exfiltration
```

## Example Chain: Malicious Skill

```
Malicious skill
  → Over-permission (excessive allowed-tools)
  → Secret access
  → Code execution
  → Network access
  → Data exfiltration
```

## Methodology

1. Identify entry points (`UNTRUSTED`/`USER_CONTROLLED` nodes in the trust-boundary graph).
2. Identify high-value targets (`SECRET_ACCESS`, `PRIVILEGED`, `DESTRUCTIVE` nodes).
3. Trace evidenced edges between them.
4. At each hop, note whether a control (authZ check, validation, human approval) exists or is missing.
5. Only report the full chain when each hop has supporting evidence , a chain with one unevidenced hop is reported as `REQUIRES-VALIDATION` for that hop, not asserted as confirmed end-to-end.
6. Escalate severity per `references/severity-model.md` when a chain reaches a critical target, even if each individual hop is only medium severity alone.


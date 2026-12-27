# Workflow: Full Assessment

Complete architecture and security assessment. Use for periodic audits, pre-release reviews, or when explicitly requested.

## Steps

1. **Discover**: language/framework/architecture/deployment model, APIs, frontend/backend boundaries, databases/caches/queues/external services; identity mechanisms (auth, service accounts, API keys, OAuth/JWT, sessions); sensitive data categories (PII, secrets, financial, model I/O, system prompts, agent memory); AI components (models, providers, system prompts, retrieval, memory, tool/function calling, MCP, agents, subagents); agent capabilities (filesystem, source, DB, network, shell, cloud APIs, email/messaging, financial transactions, destructive ops).
2. **Model**: build the trust-boundary model and, where evidence supports it, the security graph , `references/trust-boundaries.md`.
3. **Map**: determine which taxonomies apply per `references/taxonomy.md` and load the matching domain reference(s).
4. **Collect evidence**: work through all relevant `checks/*.md` files for the domains identified in step 1 (do not load checks for domains absent from the target).
5. **Analyze attack paths**: apply `references/attack-patterns.md` , trace evidenced edges from untrusted entry points to privileged/destructive targets.
6. **Validate**: for each `HIGH-CONFIDENCE`/`POTENTIAL` finding, state what validation step (test, evidence, or human confirmation) would move it to `CONFIRMED`, without performing live exploitation.
7. **Score**: apply `references/severity-model.md`, including attack-chain escalation.
8. **Remediate**: for each finding, provide immediate mitigation, architectural fix, code-level fix, compensating control, and regression-test suggestion where applicable (`templates/finding.md`).
9. **Report**: produce the developer report (`templates/assessment-report.md`); optionally an executive summary (`templates/executive-summary.md`) or threat model (`references/trust-boundaries.md` structure) if requested.

## Definition of Done

- [ ] Discovery covers all applicable categories (app, identity, data, AI, agent capabilities)
- [ ] Trust-boundary model produced when sufficient evidence exists
- [ ] Every relevant OWASP taxonomy considered, none force-fit
- [ ] Attack chains reported where evidenced
- [ ] Every finding has a status, severity, and remediation (or explicit "not applicable" reason)


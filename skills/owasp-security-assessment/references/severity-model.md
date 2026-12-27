# Severity Model

## Base Factors (CVSS-aligned)

Exploitability, attack complexity, required privileges, user interaction, confidentiality impact, integrity impact, availability impact, blast radius.

If CVSS is used for a traditional software finding, cite it explicitly and keep it separate from the agentic factors below , do not blend them into one invented number.

## Agentic Factors (additive, for AI-agent findings)

| Factor                  | Question                                                             |
| ----------------------- | -------------------------------------------------------------------- |
| Autonomy                | Can the agent act without a human in the loop?                       |
| Tool power              | How destructive/irreversible is the tool the agent can invoke?       |
| Privilege               | What identity/credentials does the agent act with?                   |
| Data reach              | What data can this path expose or modify?                            |
| Network reach           | Is this path externally reachable, or internal-only?                 |
| Persistence             | Does the compromise persist across sessions (e.g., poisoned memory)? |
| Blast radius            | Single user, single tenant, or cross-tenant/system-wide?             |
| Human-approval boundary | Is there a mandatory approval gate before impact occurs?             |

## Priority Levels

`CRITICAL → HIGH → MEDIUM → LOW → INFORMATIONAL`

## Attack-Chain Escalation

A collection of individually medium-severity findings that compose into a high-impact path should be escalated and reported as a **chained finding**, with the reasoning made explicit , not as a silently summed numerical score.

Example:

```
Prompt Injection (Medium)
  + Tool Over-Privilege (High)
  + External Network Reach (Medium)
  = Critical Attack Chain: untrusted input → goal manipulation → privileged tool → exfiltration
```

Do not invent a proprietary composite score. Show the chain and let severity follow from the worst realistic outcome along that chain, explained in prose.


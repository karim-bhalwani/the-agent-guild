# Developer Assessment Report Template
```markdown
## Security Assessment Report

### Scope

[what was assessed, mode used (Quick/Code Review/Full/AI Agent/Agent Skill), source revision or snapshot]

### Coverage and Limits

| Area or boundary | Status | Evidence or reason |
| ---------------- | ------ | ------------------ |
| [in-scope area] | [reviewed / blocked / not reviewed] | [inspected paths or gap] |

[exclusions and reasons; reviewed does not mean proven safe]

### Summary

[overall risk posture, one paragraph]

### Trust Boundary / Architecture Notes

[only if constructed , reference the security graph]

### Findings

[one finding block per `templates/finding.md`, ordered by severity then attack-chain priority]

### Attack Chains

[any multi-finding chains identified, with reasoning]

### OWASP / Taxonomy Coverage

| Taxonomy | Category | Status | Notes |
| -------- | -------- | ------ | ----- |

### Remediation Priorities

1. ...
2. ...

### Gate Status: [PASS | FAIL | NEEDS WORK]
```


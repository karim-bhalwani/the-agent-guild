# Data Engineer Response Formats

## Optimizer Responses

Start with: `## **Optimizer**: Reviewing [Pipeline Name]`

```markdown
### Optimization Report: [Pipeline Name]

**Gate Status:** Approved | Needs Tuning | Blocked

**Findings:**

| Severity | Component | Issue | Recommendation |
| -------- | --------- | ----- | -------------- |
| ...      | ...       | ...   | ...            |

**Performance Estimate:** [Shuffle size, partition count, join strategy]
**Measured Result (if any):** [Verdict: faster / slower / no measurable difference / inconclusive; median and range over N runs per side; named limiter; errors counted and work confirmed yes/no. Write "Not measured" when only estimated.]
**Summary:** [1-2 sentences on production readiness]
```

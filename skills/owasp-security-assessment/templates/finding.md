# Finding Template

Not every field must be populated. Never invent a value simply to complete the template.

```yaml
id:
title:
status: # CONFIRMED | HIGH-CONFIDENCE | POTENTIAL | REQUIRES-VALIDATION | INFORMATIONAL | FALSE-POSITIVE
severity: # CRITICAL | HIGH | MEDIUM | LOW | INFORMATIONAL
confidence:

asset:
component:
category:

description:

evidence:
  - source:
    location:
    observation:

attack_path:
  - step:

preconditions:

exploitability:

impact:

affected_data:
affected_identity:
affected_privileges:

owasp_mappings:
cwe_mappings:
attack_patterns:

recommendation:

remediation:
  immediate:
  architectural:
  code:

validation:

false_positive_conditions:
```

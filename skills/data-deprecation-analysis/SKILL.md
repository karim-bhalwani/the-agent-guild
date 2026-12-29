---
name: data-deprecation-analysis
description: "Find unused tables, views, and legacy dependencies from access logs and plan safe retirement. USE FOR: deprecation audits and stale-asset detection in data warehouses. DO NOT USE FOR: writing SQL queries (use data-analyst), building pipelines (use data-engineering), or data architecture (use architect)."
argument-hint: "[data warehouse or database to audit]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: ["data-engineering", "data-analyst"]
---

# Data Deprecation Analysis

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani | Deps: data-engineering, data-analyst

## Dependencies

Work from this skill and its references first. Load another skill only when its condition applies:

- `<copilot-home>/skills/data-analyst/SKILL.md` - when you write T-SQL to read access logs or catalog views, or must work out a warehouse model.
- `<copilot-home>/skills/data-engineering/SKILL.md` - when you change the pipelines or models that load an object to be removed.

If a needed skill cannot be loaded, name it and list what the report leaves unchecked. Never assign tiers without [tiering-thresholds.md](./references/tiering-thresholds.md): if it cannot be read, stop and tell the user.

A removal plan needs an independent review before it runs. Ask for `@guardian`; do not review your own plan.

## When to Use This Skill

- Finding unused or stale tables, views, and stored procedures
- Mapping which applications, users, and service accounts still depend on data objects
- Planning the safe retirement of data objects, or the data side of a modernization

## Workflow / Process

### Phase 1: Data Collection

1. Identify access log sources (SQL Server Audit, Splunk, application logs, ODBC traces)
2. Define key variables: Timestamp, Application_Name, Database_Object, User_Account, Query_Text
3. Set the time window. Reject logs that cover less than 12 months. With 12-17 months, state the seasonality limitation and check the business calendar before recommending removal; 18 months or more shows annual use reliably
4. Extract the logs and normalize timestamps to UTC. Keep failed attempts, but only for security findings

### Phase 2: Dead Data Detection

1. Compare the logged objects with the current catalog, and leave objects that no longer exist out of the analysis
2. Calculate Max_Access_Date per object from successful access only
3. Assign tier per the [Tiering Thresholds](./references/tiering-thresholds.md) table (Ghost/Cold/Cool/Active/Unobserved).
4. Never call a used object unused. Any successful access in the last 6 months means Active, and an object with no log entries is Unobserved, not Ghost

### Phase 3: Legacy Pattern Recognition

Load [legacy-pattern-detection.md](references/legacy-pattern-detection.md) for the patterns, risk levels, and recommended actions.

1. Match Application_Name against the legacy application patterns
2. Identify high-frequency queries from legacy applications, and flag query anti-patterns
3. Map legacy dependencies to data objects. For generic names such as "Python Script", find the owner through the service account and record it

### Phase 4: Risk Assessment & Reporting

1. Cross-reference Ghost/Cold objects with User_Account for contact information
2. Identify orphaned objects (no recent access, no known owner)
3. Flag security risks (stale service accounts, excessive permissions)
4. Generate tiered deprecation report with recommendations

## Outputs & Deliverables

- **Primary Output**: Tiered deprecation report (Ghost/Cold/Cool/Active/Unobserved counts with object details; identify Unobserved objects for high-priority manual review)
- **Secondary Output**: Legacy dependency map, contact list for last-known users, SQL/Python analysis scripts
- **Success Criteria**: All objects categorized, Ghost tier objects have owner contact info, actionable deprecation timeline
- **Quality Gate**: Zero false negatives (any successful access in the last 6 months = Active), verified with stakeholders before deprecation

## Safety Rules

Before recommending removal, check what the logs cannot show:

- Views and procedures may read tables that nobody queries directly. Trace the dependencies.
- Dynamic SQL may not appear in the logs. Check Query Store or extended events.
- Code may still name the object. Search the codebase.
- Some objects are used only for quarterly or annual reports.

Then:

- Contact the last known user. For a generic service account, find the owner through the application inventory.
- Give 30-90 days between the notice and the removal, and test downstream dependencies first.
- Archive to cold storage before deletion, and keep the archive for at least 90 days.
- Record each decision, approval, and removal.
- Report stale or orphaned service accounts, access by people who have left, excessive permissions, and sensitive data in unused objects.

## Constraints

**Technical Constraints:**

- Requires access to database audit logs or ODBC traces
- Analysis accuracy depends on log completeness and retention
- Cannot detect objects accessed via dynamic SQL not captured in logs

**Scope Constraints:**

- In Scope: Tables, views, stored procedures, functions with access logs
- Out of Scope: Application code refactoring, infrastructure changes, data migration execution

**Governance Constraints:**

- All deprecation decisions require stakeholder approval
- Maintain audit trail of deprecated objects and approval chain
- Comply with data retention policies before permanent deletion

## References

- [tiering-thresholds.md](references/tiering-thresholds.md) - Tier table and boundary rules. Load before assigning tiers
- [access-log-analysis.md](references/access-log-analysis.md) - SQL and Python for log analysis. Load when extracting or grouping logs
- [deprecation-report-template.md](references/deprecation-report-template.md) - Report format. Load when writing the report
- [legacy-pattern-detection.md](references/legacy-pattern-detection.md) - Detection rules. Load for Phase 3

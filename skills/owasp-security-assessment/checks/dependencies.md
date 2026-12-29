# Check: Dependencies

**Purpose**: Verify third-party libraries/models are tracked, scanned, and free of known vulnerabilities appropriate to the review scope.

**When to use**: Any target with a package manifest/lockfile, or models/adapters pulled from external sources.

**What to inspect**: presence of a lockfile, dependency scanning in CI (pip-audit, npm audit, safety, etc.), pinned vs. floating version ranges, model/adapter provenance (hashes/signatures), AI BOM (OWASP CycloneDX) presence.

**Evidence to collect**: actual scan tool output if available in the repo/CI config; never claim a specific dependency is vulnerable without a cited scan result or advisory , a dependency name alone is not evidence of a CVE.

**Common failure modes**: no lockfile (floating versions), no CI dependency scanning, unverified model downloads, no AI BOM for ML-heavy projects.

**Attack patterns**: known-CVE exploitation, dependency confusion, typosquatting.

**Validation strategy**: cite the exact advisory/scan result when claiming a vulnerable dependency; otherwise report "dependency X present, no scan evidence found" rather than asserting a vulnerability.

**OWASP mappings**: A03 Software Supply Chain Failures (Top 10:2025); LLM04 Supply Chain; ASI04 Agentic Supply Chain.

**Remediation guidance**: add automated dependency scanning to CI, pin versions with a lockfile, verify model signatures/hashes, maintain an AI BOM.

**False-positive considerations**: a flagged CVE may not be reachable/exploitable in the specific usage , note reachability if determinable from evidence.


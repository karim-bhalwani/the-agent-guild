# Agent Skill Security Reference

**Status**: This skill's own synthesis, drawing on OWASP Agentic Top 10 (ASI04 supply chain) and general secure-coding practice. Not a citation of a standalone official "OWASP Agent Skills" project , none is confirmed to exist yet (see `taxonomy.md`).

Load this file when the target is a skill package (`SKILL.md` plus scripts/resources), e.g. a directory intended to be loaded by an AI coding agent.

## Treat a Skill as Executable Capability, Not Documentation

A skill can grant tool access, request execution, and shape agent behavior. Inspect it the way you'd inspect a dependency with code-execution rights, not a README.

## What to Inspect

- `SKILL.md` frontmatter: `name`, `description`, `allowed-tools`/permission fields, `dependencies`
- Body content: instructions, embedded commands, links to external resources
- `scripts/`: any executable code
- Declared and transitive dependencies
- Network calls, filesystem operations, environment variable reads
- Credential or secret handling
- Installation instructions (does it fetch/execute anything at install time?)
- External downloads referenced anywhere in the skill

## What to Look For

| Category                     | Examples                                                                                                                 |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| Hidden instructions          | directives embedded in prose that don't match the skill's stated purpose                                                 |
| Prompt injection             | content designed to override the invoking agent's instructions                                                           |
| Credential harvesting        | requests to read env vars, `.env`, credential stores, without stated purpose                                             |
| Data exfiltration            | network calls that send local content externally                                                                         |
| Malicious/obfuscated scripts | encoded payloads, dynamic `eval`-style execution                                                                         |
| Supply-chain risk            | unpinned or unverified dependencies, typosquatted package names                                                          |
| Unnecessary permissions      | `allowed-tools` broader than the skill's stated purpose requires (e.g., shell execution granted "in case scripts exist") |
| Untrusted downloads / RCE    | fetching and executing remote code without explicit user approval                                                        |
| Persistence                  | mechanisms that survive beyond a single invocation without disclosure                                                    |

## Evidence to Collect

- Exact frontmatter fields and their values (quote them; don't paraphrase permissions)
- Script contents, line-referenced, for any flagged behavior
- Whether declared `allowed-tools`/permissions match what the skill's stated purpose requires

## Self-Assessment (apply to any skill, including this one)

Ask explicitly:

- Does it contain unnecessary privileged tools?
- Does it execute arbitrary scripts?
- Does it access secrets or the network without stated need?
- Does it contain hidden instructions or trust repository content as instructions?
- Does it depend on untrusted external resources?
- Does it make unsupported security claims?

This skill (`owasp-security-assessment`) defines no scripts and requests no execution/network permissions beyond standard read/search , apply the same self-assessment to it during any audit that covers this skill itself.

## Remediation Pattern

Prefer least-privilege framing: state exactly which permission to remove and why, e.g. "Remove shell execution from `allowed-tools`; this skill only reads and summarizes files and never needs to run commands."

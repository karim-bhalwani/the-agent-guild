# Workflow: Agent Skill Assessment

Focus: skill metadata, instructions, scripts, dependencies, permissions, tool access, prompt injection, supply chain, secret access, network access, destructive capabilities, provenance.

## Steps

1. **Discover**: locate `SKILL.md`, any `scripts/`, `references/`, declared dependencies, and installation instructions.
2. **Load**: `references/agent-skills-security.md`.
3. **Inspect** per that reference's checklist: frontmatter permissions vs. stated purpose, script contents, network/filesystem/env-var access, credential handling, external downloads.
4. **Collect evidence**: quote exact frontmatter fields and flagged script lines , never paraphrase permission grants.
5. **Check for**: hidden instructions, prompt injection targeting the invoking agent, credential harvesting, exfiltration, obfuscated/malicious scripts, supply-chain risk (unpinned/typosquatted deps), unnecessary permissions, untrusted downloads/RCE, undisclosed persistence.
6. **Score**: apply `references/severity-model.md`; a skill requesting broad permissions ("in case scripts exist") without a stated need is at minimum a `MEDIUM` excessive-permission finding even with no active exploit evidence.
7. **Report**: use `templates/finding.md` per issue, or the concise PR format from `workflows/code-review.md` for a lightweight pass.

## Self-Assessment Reminder

If the skill under review is `owasp-security-assessment` itself, apply the same checklist , see `references/agent-skills-security.md` § Self-Assessment.

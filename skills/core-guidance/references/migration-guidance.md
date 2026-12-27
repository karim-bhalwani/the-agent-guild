# Migration and Modernization Guidance

## Overview

This guide documents the modernization of customization artifacts from legacy prompt files and redundant reasoning rituals toward modular, evidence-grounded skills and concise adapters.

## Architecture Guidelines

1. **Prompt Absorption**:
   - Prompt files (`*.prompt.md`) are retired.
   - Command modes, argument hints, and validation workflows are absorbed into their owning skills or agents.
   - Invocation happens through agent delegation or skill triggers.

2. **Skill Lean Architecture**:
   - Primary `SKILL.md` bodies stay focused on activation boundaries (`USE FOR`, `DO NOT USE FOR`), core workflow, and safety gates.
   - Extended checklists, failure catalogs, templates, and deep reference docs live in `references/` or `templates/` and are linked on-demand.
   - Script-backed deterministic operations live in `scripts/`.

3. **Reasoning & Verification Streamlining**:
   - Standalone meta-reasoning wrappers (`thinker`) and repetitive verification rituals (`verification-before-completion`) are retired.
   - Domain skills own their direct proof commands (`uv run pytest ...`, verifier scripts).
   - Factual claims are validated through direct tool output.

4. **Portable Core vs Platform Plumbing**:
   - Platform plumbing (such as `applyTo`, `tools`, `handoffs`, `target`) remains isolated in top-level frontmatter of instructions and agent definitions.
   - Reusable policy text contains only portable, model-agnostic guidelines.

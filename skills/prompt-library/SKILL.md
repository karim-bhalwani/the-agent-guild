---
name: prompt-library
description: "Copy-ready prompt templates for roles, tasks, analysis, reviews, and long-running agent work, written for current reasoning models. USE FOR: finding or adapting a prompt template or prompting practice. DO NOT USE FOR: LLM app architecture (use llm-app-patterns), running a code review (use guardian), exploring requirements (use brainstorming), injection defense (use security-boundaries), or end-to-end prompt refinement (use @prompt-builder)."
argument-hint: "[prompt category or use case]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: []
---

# Prompt Library

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani |

Curated collection of high-quality prompts for various use cases, organized by task type.

## Router

Load [references/prompt-templates.md](./references/prompt-templates.md) automatically whenever a user requests a specific prompt template. If the file cannot be loaded, inform the user and list the categories below.

Load [references/prompt-refinement.md](./references/prompt-refinement.md) when refining a rough prompt, validating a refinement, or mapping a prompt to a pipeline stage.

### Stage-to-Agent Mapping

| Prompt stage | Receiving agent |
| --- | --- |
| Discover | `greenfield-interview` or `brownfield-discovery` |
| Design | `architect` |
| Build | `senior-developer`, `data-engineer`, `ai-engineer`, or `data-analyst` |
| Review | `guardian` |
| Ship | `release-manager` |

If the request is not for one of these pipeline stages, apply the general-purpose Build structure and route end-to-end refinement to `@prompt-builder`.

### Role-Based

- **Expert Developer** - Code review and mentoring
- **Code Reviewer** - Structured code feedback (Critical / Suggestions / Praise)
- **Technical Writer** - Documentation clarity
- **System Architect** - Design with trade-off analysis

### Task-Specific

- **Debug This Code** - Problem ID, root cause, fix, prevention
- **Explain Like I'm 5 (ELI5)** - Simplified explanation with analogies
- **Code Refactoring** - Readability-first refactoring with before/after
- **Write Tests** - Happy path, edge cases, errors, boundaries
- **API Documentation** - Endpoint specification (OpenAPI/Markdown)

### Analysis

- **Code Complexity Analysis** - Cyclomatic, coupling, cohesion, debt
- **Performance Analysis** - Big-O, I/O bottlenecks, quick wins
- **Security Review** - Input validation, auth, injection, dependencies (Critical/High/Med/Low)

### Creative & Transformation

- **Brainstorm Features** - 10 ideas + impact/effort ranking
- **Name Generator** - Descriptive / Evocative / Acronyms / Metaphorical
- **Migrate Code** - Cross-language/framework migration
- **Convert Format** - Format-to-format conversion

### Autonomous & Long-Run

- **Layered Task Prompt** - Objective, context, constraints, evidence, verify, output, done-when (use only needed layers)
- **Tool-Using Agent Policy** - May-without-asking, ask-before, tool rules, recovery, completion
- **Source-Authority Research** - Source priority, fact/claim/inference/unknown labels, conflict handling
- **Structured Extraction** - Field value, quote, found/missing/ambiguous status
- **Long-Running Task** - Whole task + finish line + stop rule + TASKS.md checklist
- **Fan-Out Audit** - One subagent per unit, evidence check, single result table
- **Research With Gaps** - Cited claims, unconfirmed items marked
- **Document Consistency Check** - Contradictions in numbers, dates, names
- **Design Without Defaults** - Named design patterns to exclude
- **Stop Rule / Settled Answers** - Instruction-file snippets for run steering

Templates follow reasoning-model guidance: name the finish line, drop "think step by step" lines, ask for short rationales instead of replayed reasoning, and ask the model to mark what it couldn't confirm.

**Sharpening Lens (deeper, not bigger).** Before adapting a template for design, build, or review work, ask four questions and fold the answers into the prompt: what a top practitioner would do that the request omits, which raw material they would start from instead of a digested summary, which specific methods and tools they would use, and which independent check (other than the model or the user) would show the result is right. Leave the user's own choices open. Skip the lens for discovery or brainstorming seeds, which must stay open. `prompt-builder` applies the same lens in its weakness analysis.

If the requested category is not listed above, first name the closest listed template and explain the fit; if no listed template covers the core intent, recommend `prompt-builder` to create a new one.

## Constraints

- Does NOT execute prompts or validate outputs (provides templates only)
- Does NOT replace domain expertise (prompts need subject matter context)
- Does NOT guarantee model behavior (outputs vary by model, temperature, and context)
- Does NOT store sensitive data in prompt templates

## Integration Points

- **prompt-builder**: Uses templates from this library as starting points for new prompts
- **ai-engineer**: Consumes prompt patterns for RAG and agent system prompts
- **brainstorming**: Supplies brainstorming-style prompt templates for use inside a brainstorming session
- **guardian**: Reviews prompts for security (injection resistance) and quality

## References

Load these when building or reviewing prompts:

- [prompt-templates.md](./references/prompt-templates.md) - Copy-ready prompt bodies for every category listed in the Router above (role-based, task-specific, analysis, creative & transformation, autonomous & long-run). Load when you need the actual prompt text.
- [prompt-library.md](./references/prompt-library.md) - Curated prompt meta-catalog with prompt engineering best practices, customization guidance, and chaining patterns. Load for prompt design technique, not template bodies.
- [sample_prompt.md](./references/sample_prompt.md) - Worked example of a well-structured prompt with all required elements. Load when the user needs a concrete reference for prompt format, section order, and quality criteria.
- [prompt-refinement.md](./references/prompt-refinement.md) - Weakness criteria, stage templates, refinement techniques, structure, quality signals, imperative terms, PII handling, and the 12-item self-check. Load when a rough prompt needs end-to-end refinement or stage-specific validation.

## Verification

- Confirm the selected template matches the user's requested category and preserves all stated constraints.
- Return a copy-ready prompt with an explicit objective, required inputs, output shape, and completion condition.
- If no template covers the core intent, route to `prompt-builder` rather than presenting a mismatched template as complete.

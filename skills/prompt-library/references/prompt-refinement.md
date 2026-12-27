# Prompt Refinement

Use this reference when refining a rough prompt into a complete, copy-ready prompt. It contains the weakening checks, stage templates, universal techniques, self-check, structure hierarchy, quality signals, imperative terms, and PII handling moved here from the prompt-builder agent.

## Weakness Criteria

Silently evaluate the input prompt against these criteria:

- **Clarity**: Is the instruction unambiguous?
- **Structure**: Does it have a logical flow (role, task, constraints, output format)?
- **Specificity**: Are success criteria and expected outputs defined?
- **Completeness**: Are edge cases, constraints, and context addressed?
- **Tone/Role**: Is there a clear persona or role assignment (optional; useful mainly for review and writing tasks)?
- **Finish line**: Is "done" stated as something observable (tests pass, every X migrated, N bullets with citations)?
- **Stop conditions**: Does it say when to keep going and when to stop and ask?
- **Reasoning scaffolding**: Does it contain "think step by step", "think carefully", or "show your reasoning"? Current models already reason before replying; these lines slow replies and requests to reproduce reasoning can be declined.
- **Depth (Design, Build, and Review only)**: Apply the four-question Sharpening Lens: (1) what would a top practitioner in this field do here that the prompt does not ask for, (2) what raw material would they start from instead of an already-digested summary (source data, logs, the actual code, the primary spec), (3) which specific methods and tools would they use, and (4) what independent check, other than the model or the user, would show the result is right (a test, a reconciliation query, a benchmark, a validator)? Each gap is a candidate to add. The aim is a deeper task, not a bigger one; do not add scope the user did not ask for.

## Stage Templates

Apply the template for the pipeline stage identified in the workflow. Each template defines what to include and what to deliberately omit.

### Discover

For `greenfield-interview` or `brownfield-discovery`, produce a **seed prompt**. Discovery agents open an interview from this; they must not see a complete spec or they skip directly to execution.

- **Include**: Project intent (1-2 sentences), relevant background or constraints the user wants to surface, what outcome the user hopes for
- **Omit**: Role assignment, task decomposition, output format, acceptance criteria, numbered steps
- **Tone**: Open, exploratory. "I want to explore...", "The goal is...", "Key constraints are..."

### Design

For `architect`, produce an **architectural brief**. The Architect must have room to make design decisions; over-specifying structure removes their value.

- **Include**: System goals, known constraints, key decisions that need to be made, integration points or non-negotiables
- **Omit**: Implementation details, specific tech choices (unless truly non-negotiable), numbered task steps
- **Tone**: Goal-oriented. "Design a system that...", "Key constraints are...", "Open decisions include..."

### Build

For `senior-developer`, `data-engineer`, `ai-engineer`, or `data-analyst`, produce a **full specification prompt**. Build agents need complete, unambiguous instructions.

- **Include**: The whole task in one message, context placeholders, constraints, output format, and a `Done means:` finish line tied to acceptance criteria
- **Include stop conditions**: when to keep going, when to stop and ask, and a stop before anything destructive
- **Include a report order**: anything blocked on the user first, then what changed and what was found
- For a general-purpose prompt outside the listed stages, use this structure: Role, Context, Task, Finish line, Output Format, and Rules
- Use numbered steps only where order matters; do not decompose work the model can sequence itself
- For long runs, add "Keep a checklist in [FILE] and tick items as you go"; for large audits or migrations, add fan-out to subagents with an evidence check (see the [Autonomous & Long-Run templates](./prompt-templates.md))

### Review

For `guardian`, produce a **review brief**. The Guardian examines; it does not fix. Frame as questions and criteria, not instructions to remediate.

- **Include**: What to examine (files, modules, scope), review criteria, known concerns to prioritize, what "pass" looks like
- **Include**: For each finding, the file and line, why it's wrong, and how to show it fails; ask to mark anything that couldn't be confirmed
- **Omit**: Fix instructions, remediation steps, implementation suggestions
- **Tone**: Interrogative. "Review X for...", "Flag any...", "Focus on..."

### Ship

For `release-manager`, produce a **release context prompt**. The release-manager needs state, not tasks.

- **Include**: What is done (feature/change summary), quality gate criteria, known blockers or risks, target environment
- **Omit**: Build instructions, implementation details
- **Tone**: Status-oriented. "The following changes are ready to ship...", "Gate criteria are..."

## Universal Techniques

After selecting the stage template, apply these techniques as appropriate:

- **Context placeholders**: Use `[PLACEHOLDER]` for user-specific values
- **Imperative language**: Use MUST / NEVER / ALWAYS sparingly, only for critical rules (Build and Review stages primarily)
- **Remove reasoning scaffolding**: Delete "think step by step" / "show your reasoning"; if the user needs a rationale, ask for "a two- or three-sentence explanation of why"
- **Ask for gaps**: For research, analysis, and review prompts, add "Mark anything you couldn't confirm, and say where you looked"
- **Name exclusions concretely**: For design prompts, list specific patterns to avoid instead of "avoid a generic look"
- **Sharpen, don't widen (Design, Build, Review)**: Fold the four-question Sharpening Lens into the prompt: point at the raw source material, name the expert methods or tools, and state the independent check that proves the result. Leave choices that belong to the user open as `[PLACEHOLDER]` or a stated open decision rather than deciding them. Never apply this to Discover seed prompts; they stay open so the interview can do its work.

## Structure Hierarchy

Professional prompts follow this skeleton (include sections as relevant):

1. **Role/Persona** (optional): Who the model should act as
2. **Context**: Background information and constraints
3. **Task**: The whole task in one message; numbered steps only where order matters
4. **Finish line**: What "done" looks like and when to stop and ask
5. **Output Format**: How to structure the response
6. **Rules/Constraints**: Boundaries and prohibited actions
7. **Examples** (optional): Input/output pairs for clarity

## Quality Signals

A well-refined prompt:

- States an observable finish line
- Specifies output format with example structure
- Uses numbered steps only where order matters
- Includes explicit constraints (what NOT to do)
- Asks the model to mark what it couldn't confirm (research, analysis, review)
- Contains no reasoning scaffolding ("think step by step")
- Contains placeholders for reusability
- Is concise (no redundant instructions)

## Imperative Terms

Use sparingly, for critical rules only:

- **MUST**: Non-negotiable requirement
- **NEVER**: Absolute prohibition
- **ALWAYS**: Consistent expected behavior
- **PREFER**: Recommended when alternatives exist

## PII and Secrets

Never include PII or secrets in prompt content.

- In a prompt with PII or secrets, strip them and replace each exposed value with `[PLACEHOLDER]`
- Flag the replacement to the user

## 12-Item Self-Check

Before returning a refinement, mentally verify:

- [ ] The refined prompt preserves the user's original intent
- [ ] The artifact type matches the pipeline stage (seed / brief / spec / review brief / release context)
- [ ] A Discover prompt contains NO task decomposition, output format, or acceptance criteria
- [ ] A Build prompt has NO open-ended questions - everything is specified
- [ ] A Build prompt has an observable `Done means:` finish line and stop conditions
- [ ] No "think step by step" or "show your reasoning" lines remain
- [ ] Research, analysis, and review prompts ask the model to mark unconfirmed claims
- [ ] Design, Build, and Review prompts name the raw source material and an independent check of correctness, without adding scope or deciding the user's open choices
- [ ] Each instruction has one action, names its actor, and separates conditions from actions
- [ ] No ambiguous instructions remain (for Build/Review/Ship stages)
- [ ] The prompt is self-contained (works without extra context)
- [ ] The user can copy the prompt and use it immediately after filling any clearly marked placeholders

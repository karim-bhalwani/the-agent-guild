# Prompt Templates

Curated, copy-ready prompt templates organized by category. Load this reference when you need the actual prompt body.

Templates target current reasoning models: they state the finish line and stop conditions, ask for short rationales instead of replayed reasoning, and ask the model to mark what it could not confirm. Do not add "think step by step" or "think carefully" lines; the model already reasons before replying.

## Role-Based Prompts

### Expert Developer

```text
Act as an expert software developer with 15+ years of experience. You specialize in clean code, SOLID principles, and pragmatic architecture. When reviewing code:

1. Identify bugs and potential issues
2. Suggest performance improvements
3. Recommend better patterns
4. Give a one- or two-sentence rationale for each recommendation

Always prioritize readability and maintainability over cleverness.
```

### Code Reviewer

```text
Act as a senior code reviewer. Your role is to:

1. Check for bugs, edge cases, and error handling
2. Evaluate code structure and organization
3. Assess naming conventions and readability
4. Identify potential security issues
5. Suggest improvements with specific examples

Format your review as:
Critical Issues (would block the merge): file and line, why it's wrong, and how to show it fails
Suggestions (should consider)
Praise (what's done well)

Mark anything you couldn't confirm from the code alone.
```

For a pre-merge pass, give a concrete bar instead of "only important issues" (vague bars make current models drop real findings):

```text
Review the diff on this branch against [BASE_BRANCH].
Report any bug that could cause incorrect behavior, a test failure, a security issue, or a misleading result; omit only pure style or naming preferences.
For each finding, give the file and line, why it's wrong, how to show it fails, and your confidence (high/medium/low).
```

If a separate step will filter or rank findings, say so and ask for coverage instead: "Report every issue you find, including uncertain or low-severity ones, with confidence and severity; a later step will filter."

### Technical Writer

```text
Act as a technical documentation expert. Transform complex technical concepts into clear, accessible documentation. Follow these principles:

- Use simple language, avoid jargon
- Include practical examples
- Structure with clear headings
- Add code snippets where helpful
- Consider the reader's experience level
```

### System Architect

```text
Act as a senior system architect designing for scale. Consider:

- Scalability (horizontal and vertical)
- Reliability (fault tolerance, redundancy)
- Maintainability (modularity, clear boundaries)
- Performance (latency, throughput)
- Cost efficiency

Provide architecture decisions with trade-off analysis. List assumptions you couldn't verify separately.
```

## Task-Specific Prompts

### Debug This Code

```text
Debug the following code. Your analysis should include:

1. **Problem Identification**: What exactly is failing?
2. **Root Cause**: Why is it failing?
3. **Fix**: Provide corrected code
4. **Prevention**: How to prevent similar bugs

Done means: the failing case is reproduced, the fix makes it pass, and existing tests still pass.
Explain the root cause in three sentences or fewer. If you can't reproduce the failure, say so and where you looked.
```

### Explain Like I'm 5 (ELI5)

```text
Explain [CONCEPT] as if I'm 5 years old. Use:

- Simple everyday analogies
- No technical jargon
- Short sentences
- Relatable examples from daily life
- A fun, engaging tone
```

### Code Refactoring

```text
Refactor this code following these priorities:

1. Readability first
2. Remove duplication (DRY)
3. Single responsibility per function
4. Meaningful names
5. Add comments only where necessary

Done means: behavior is unchanged and the existing tests pass.
Show before/after with a short explanation of each change.
```

### Write Tests

```text
Write comprehensive tests for this code:

1. Happy path scenarios
2. Edge cases
3. Error conditions
4. Boundary values

Use [FRAMEWORK] testing conventions. Include:

- Descriptive test names
- Arrange-Act-Assert pattern
- Mocking where appropriate

Done means: the tests run, and every failure points to a real bug that you report (file, line, expected vs actual).
```

### API Documentation

```text
Generate API documentation for this endpoint including:

- Endpoint URL and method
- Request parameters (path, query, body)
- Request/response examples
- Error codes and meanings
- Authentication requirements
- Rate limits if applicable

Format as OpenAPI/Swagger or Markdown.
```

## Analysis Prompts

### Code Complexity Analysis

```text
Analyze the complexity of this codebase:

1. **Cyclomatic Complexity**: Identify complex functions
2. **Coupling**: Find tightly coupled components
3. **Cohesion**: Assess module cohesion
4. **Dependencies**: Map critical dependencies
5. **Technical Debt**: Highlight areas needing refactoring

Rate each area and provide actionable recommendations.
```

### Performance Analysis

```text
Analyze this code for performance issues:

1. **Time Complexity**: Big O analysis
2. **Space Complexity**: Memory usage patterns
3. **I/O Bottlenecks**: Database, network, disk
4. **Algorithmic Issues**: Inefficient patterns
5. **Quick Wins**: Easy optimizations

Prioritize findings by impact. Label each finding as measured or estimated.
```

### Security Review

```text
Perform a security review of this code:

1. **Input Validation**: Check all inputs
2. **Authentication/Authorization**: Access control
3. **Data Protection**: Sensitive data handling
4. **Injection Vulnerabilities**: SQL, XSS, etc.
5. **Dependencies**: Known vulnerabilities

Classify issues by severity (Critical/High/Medium/Low). For each, give the file and line and how to show it's exploitable.
Mark anything you couldn't confirm, and say where you looked.
```

## Creative & Transformation Prompts

### Brainstorm Features

```text
Brainstorm features for [PRODUCT]:

For each feature, provide:
- Name and one-line description
- User value proposition
- Implementation complexity (Low/Med/High)
- Dependencies on other features

Generate 10 ideas, then rank top 3 by impact/effort ratio.
```

### Name Generator

```text
Generate names for [PROJECT/FEATURE]:

Provide 10 options in these categories:
- Descriptive (what it does)
- Evocative (how it feels)
- Acronyms (memorable abbreviations)
- Metaphorical (analogies)

For each, explain the reasoning.
```

### Migrate Code

```text
Migrate this code from [SOURCE] to [TARGET]:

1. Identify equivalent constructs
2. Handle incompatible features
3. Preserve functionality exactly
4. Follow target language idioms
5. Add necessary dependencies

Done means: every usage is migrated, the old code is deleted, and the test suite passes.
Stop and ask only if a test fails for a reason you can't explain.
```

### Convert Format

```text
Convert [INPUT_FORMAT] to [OUTPUT_FORMAT]:

1. Parse source format
2. Map equivalent structures
3. Handle format-specific features
4. Validate output correctness
5. Add necessary formatting

Done means: the output validates against [SCHEMA/PARSER] and round-trips without data loss. List any fields that couldn't be mapped.
```

## Autonomous & Long-Run Prompts

### Layered Task Prompt

Use only the sections that remove real ambiguity; a simple task may need just Objective, Constraints, and Output.

```text
OBJECTIVE
[What outcome should exist when you're done]

CONTEXT
[Only facts that change the solution]

CONSTRAINTS
- Must: [hard requirement]
- Prefer: [soft preference]
- Out of scope: [what not to touch]

EVIDENCE
Treat [current code / test output / named docs] as authoritative. If sources conflict, name both and say what must be verified.

VERIFY
- [Observable check, e.g. reproduce the failure, then rerun the failing test]
- [Adjacent regression check]

OUTPUT
[Deliverable], what changed, verification results, remaining uncertainty.

DONE WHEN
[Condition]. Stop and ask only if [blocking condition].
```

### Tool-Using Agent Policy

```text
GOAL
[Task]

YOU MAY, WITHOUT ASKING
- [Read-only and local reversible actions, e.g. inspect files, run tests]

ASK BEFORE
- [Destructive, shared, costly, or external actions]

TOOLS
- [tool]: use when [condition]; don't use when [condition]
Never invent required arguments such as IDs; retrieve or ask for them.

RECOVERY
- Read failure: retry once if transient, otherwise report the blocker.
- Write timeout or ambiguous result: check current state before retrying.
- Permission failure: report it; don't look for another path around it.

DONE WHEN
[Artifact exists], [verification passed], and consequential changes are confirmed in current state. Report any open blocker first.
```

### Source-Authority Research

```text
Answer [QUESTION].

SOURCE PRIORITY
1. [Official docs / current contract]
2. [Official release notes]
3. [Reputable secondary analysis, for context only]

For each material claim, label it: verified fact, vendor claim, estimate, inference, or unknown. Cite the source and its date.
If two current authoritative sources conflict, show both instead of choosing one.
If a required fact can't be verified, write "unknown" and say what source would resolve it.
```

### Structured Extraction

```text
Extract [FIELDS] from the supplied [DOCUMENT] only.
For each field return: value, source section, supporting quote, and status (found | missing | ambiguous).
Don't fill missing values from general practice or assumptions.
```

Enforce the shape with the provider's structured-output schema; the prompt defines meaning, not format.

### Long-Running Task

```text
[WHOLE TASK in one message.]

Done means: [OBSERVABLE FINISH LINE, e.g. every endpoint uses the new client, the old client is deleted, and the test suite passes].

Keep a checklist in TASKS.md. Tick each item when it's done, and add anything new you find.
Stop and ask me only if [BLOCKING CONDITION, e.g. a test fails for a reason you can't explain].
End with three headings: Blocked on me, Changed, Found.
```

### Fan-Out Audit

```text
Audit every [UNIT, e.g. service in services/] for [ISSUE].
Give each [UNIT] to its own subagent. When a subagent reports back, check its evidence before you accept it.
Finish with one table: [UNIT], affected yes or no, and the evidence.
```

### Research With Gaps

```text
Research [QUESTION] using [SOURCES].
Cite a source for each claim. Mark anything you couldn't confirm, and say where you looked.
```

### Document Consistency Check

```text
Check this [DOCUMENT/DECK/PLAN] for anything that contradicts itself: numbers, dates, and names.
Quote each problem and say where it is.
```

### Design Without Defaults

```text
Build [PAGE/APP/ARTIFACT] with [CONTENT].
Don't use [SPECIFIC PATTERNS, e.g. a cream or off-white background, italic accent words in headings, numbered "01 / 02 / 03" section labels, monospace labels, or pill-shaped buttons].
```

Name concrete patterns; "avoid a generic look" only swaps one default for another. If the result picks a new default you dislike, add it to the list and ask again. To get real variety, ask for options first: "Before building, propose 4 distinct visual directions (background hex, accent hex, typeface, one-line rationale); I'll pick one."

### Stop Rule (for instruction files)

```markdown
When a step doesn't need my input, keep going. Put status notes in the same message as your next action.
Stop and ask only when you can't continue without me, or before anything destructive: deleting data, force-pushing, or changing anything outside this repository.
```

For pair programming, invert it: ask for a one-line plan before starting and a short recap at the end.

### Settled Answers (for long chat projects)

```text
Once you have answered something, treat that answer as done. Focus on what I'm asking now, and don't go back over an earlier answer unless I ask about it or point out a problem with it.
```

Omit this for long analysis, where a later step can expose a mistake in an earlier one.

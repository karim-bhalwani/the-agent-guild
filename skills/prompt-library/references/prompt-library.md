---
name: prompt-library
description: Curated collection of high-quality prompts for software development and analysis. Includes role-based prompts, task-specific templates, analysis frameworks, and prompt patterns. Use when needing prompt templates for code review, debugging, testing, refactoring, or generating technical documentation.
version: "2.0.3"
dependencies: []
tags:
  - prompts
  - ai
  - development
  - templates
  - analysis
---

# Prompt Library

Curated, battle-tested prompts for common software development and analysis tasks.

## When to Use This Skill

Use when:

- Creating role-based prompts ("Act as X")
- Needing task-specific prompt templates
- Building prompts for code analysis or refactoring
- Generating prompts for testing or documentation
- Looking for prompt patterns and structures
- Improving prompt effectiveness and results

---

## Core Capabilities

1. **Role-Based Prompts** - Expert developer, code reviewer, architect, technical writer
2. **Task-Specific Prompts** - Debug, refactor, test, document, analyze
3. **Analysis Frameworks** - Complexity, performance, security analysis
4. **Creative & Transformation** - Brainstorming, naming, code migration, format conversion
5. **Prompt Engineering** - Patterns and best practices for effective prompting
6. **Specialized Prompts** - Domain-specific prompts for different roles

---

## Quick Prompt Lookup

### By Role

- **Expert Developer** - Code review and mentoring
- **Code Reviewer** - Structured code feedback
- **Technical Writer** - Documentation clarity
- **System Architect** - Design and scalability

### By Task

- **Debug This Code** - Root cause analysis
- **Explain Like I'm 5** - Simplified explanations
- **Code Refactoring** - Improving code quality
- **Write Tests** - Comprehensive test creation
- **API Documentation** - Endpoint specification

### By Analysis Type

- **Code Complexity** - Cyclomatic complexity and coupling
- **Performance Analysis** - Algorithmic and I/O bottlenecks
- **Security Review** - Vulnerability assessment
- **Brainstorm Features** - Feature ideation and prioritization

---

## Reference Guide

### [Prompt Library](prompt-library.md)

**Use when:** Looking for specific prompt templates

Complete prompts organized by:

- Role-based prompts (11+ templates)
- Task-specific prompts (8+ templates)
- Analysis prompts (3+ templates)
- Creative and transformation prompts

---

## How to Use These Prompts

### Effective Prompt Usage

1. **Select** the appropriate prompt template
2. **Customize** with your specific code/context
3. **Add context** if needed (language, framework, constraints)
4. **Specify format** if output format matters
5. **Iterate** - refine based on results

### Prompt Customization

```text
Base Template:
"Act as a code reviewer. Review this [LANGUAGE] code..."

Customized:
"Act as a code reviewer. Review this Python code for:
- Bug safety (using pytest)
- Performance (big-O analysis)
- Style (PEP 8 compliance)
- Security (OWASP top 10)

Format as table with severity."
```

## Prompt Engineering Best Practices

- ✅ **Be specific**: Vague prompts → vague results
- ✅ **Show examples**: Include input/output examples
- ✅ **Use roles**: "Act as X" increases consistency
- ✅ **Set constraints**: Specify what matters most
- ✅ **Name the finish line**: State what "done" looks like and when to stop and ask
- ✅ **Ask for a short rationale**: "Explain why you chose this in three sentences", not a replay of internal reasoning
- ✅ **Ask for gaps**: "Mark anything you couldn't confirm, and say where you looked"
- ✅ **Include context**: Provide relevant background; attach charts and screenshots instead of retyping them
- ✅ **Iterate**: Refine prompts based on results
- ✅ **Format output**: Specify desired format (JSON, table, etc.); ask for the finished file, not an outline

## Prompting Capable Reasoning Models

Current reasoning models think before every reply and sustain long, multi-step work. Adjust older prompts accordingly:

| Old habit                                  | Replace with                                                               |
| :----------------------------------------- | :------------------------------------------------------------------------- |
| "Think step by step" / "think carefully"   | Delete it. For simple questions say "Answer directly"; tune effort instead |
| "Show your reasoning"                      | "Explain why you chose this approach in three sentences"                   |
| Splitting work into many small prompts     | Hand over the whole task with a finish line and stop conditions            |
| "Avoid a generic look"                     | List the specific design patterns to leave out                             |
| Tracking progress in chat scrollback       | "Keep a checklist in TASKS.md and tick items as you go"                    |
| One agent auditing a large codebase        | Fan out to subagents; verify each subagent's evidence before accepting it  |
| MUST / CRITICAL / NEVER for ordinary rules | Plain "Use X when Y" plus the reason; reserve emphasis for safety rules    |
| Only "don't" instructions                  | Say what to do instead ("write flowing prose", not "no markdown")          |
| "Can you suggest changes..."               | Action verb when you want action: "Change this function to..."             |
| Instruction applied to one item            | State scope: "Apply this to every section, not just the first"             |
| Long persona ("world-class expert...")     | One line of role only if it changes decisions or output                    |
| "Use tools when needed"                    | Say when each tool is required, optional, or forbidden                     |
| "Only report important issues" in reviews  | A concrete bar, or coverage first with confidence and severity             |
| Only prohibitions for agents               | Also list what it may do without asking, so it doesn't stop early          |
| Same rule repeated in several forms        | State it once; duplicates add noise and can contradict                     |

Keep human checkpoints before destructive or hard-to-undo actions even when the prompt says "keep going". Source: [Getting the most out of Opus 5.5](https://claude.dev/blog/getting-the-most-out-of-opus-5-5/).

## Common Prompt Mistakes

| Mistake             | Fix                                      |
| :------------------ | :--------------------------------------- |
| Too vague           | Add specific details and constraints     |
| No format specified | Show desired output format/structure     |
| Too long            | Cut restated rules; keep the task, finish line, and constraints |
| No finish line      | State what "done" looks like and when to stop and ask           |
| No role defined     | Use "Act as [role]" for consistency      |
| Missing context     | Include relevant code, frameworks, goals |
| No examples         | Show input/output example                |

---

## Advanced Prompting Techniques

### Prompt Chaining

Chain multiple prompts for complex tasks when you need a human checkpoint between stages. Otherwise, hand a capable model the whole task in one message with a finish line (see Long-Running Task in [prompt-templates.md](prompt-templates.md)).

1. Analyze problem (analysis prompt)
2. Generate solutions (creative prompt)
3. Implement solution (coding prompt)
4. Test solution (testing prompt)
5. Document solution (documentation prompt)

### Few-Shot Prompting

Include examples in your prompt:

```text
Code Review Format:
❌ Issue 1: [Problem]
   → [Solution]

✅ Good: [What works well]

Show this format for my code:
[Your code here]
```

### System Prompts

Define behavior at the system level:

```text
You are a world-class software engineer.
You prioritize:
1. Code clarity over cleverness
2. Maintainability over performance micro-optimizations
3. User safety over feature completeness
```

---

## Prompt Organization

Prompts are organized by:

- **Context**: Role-based vs task-based
- **Complexity**: Simple vs multi-step
- **Domain**: Code, analysis, creative, transformation
- **Output format**: Structured vs narrative

Each prompt can be:

- Used as-is for common scenarios
- Customized for specific needs
- Combined with other prompts
- Iterated based on results

---

## Success Metrics for Prompts

Good prompts should:

- ✅ Produce consistent results
- ✅ Follow specified format
- ✅ Include a short rationale and mark unconfirmed claims
- ✅ Address all requested aspects
- ✅ Be useful without modification

If a prompt isn't working:

- Add more specific constraints
- Include examples
- State the finish line and stop conditions
- Provide more context
- Try a different role perspective

---

## Dependencies

None - can be used independently



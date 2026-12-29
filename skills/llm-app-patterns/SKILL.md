---
name: llm-app-patterns
description: "Production LLM application patterns: RAG, agents, prompting current models, LLMOps. USE FOR: designing RAG pipelines, agent architectures, app prompts, evals, caching, fallbacks, and the LLMOps lifecycle. DO NOT USE FOR: security assessment (use owasp-security-assessment), reusable prompt templates (use prompt-library), or data pipelines (use data-engineering)."
argument-hint: "[LLM pattern to apply]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: ["architect", "data-engineering", "ops"]
---

# LLM Application Patterns

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani | Deps: architect, data-engineering, ops

## Dependencies

Work from this skill and its references first. Load another skill only when its condition applies:

- `<copilot-home>/skills/architect/SKILL.md` - when the work adds or changes a module boundary, an API contract, or a data model. Treat the retriever, generator, and evaluator as replaceable modules.
- `<copilot-home>/skills/data-engineering/SKILL.md` - when you build or change the pipeline that ingests, embeds, or refreshes the corpus.
- `<copilot-home>/skills/ops/SKILL.md` - when you set up deployment, CI/CD, or model release for the application.

If a needed skill cannot be loaded, name it and say which guidance may be incomplete.

## When to Use This Skill

- Building or reviewing retrieval-augmented generation (RAG), agents with tools, or prompt templates inside an application
- Choosing between a plain prompt, RAG, and an agent, or between agent architectures
- Setting up evaluation, monitoring, caching, rate limits, and fallbacks for LLM calls

## Pattern References

Load the reference for the task before designing or writing code. Load more than one when the task needs it, such as an agent that retrieves. If a file cannot be loaded, say which one is missing and that detailed guidance is unavailable.

| Load when | Reference |
| --- | --- |
| Unsure which pattern applies | [pattern_summary.md](./references/pattern_summary.md) - one-page decision guide |
| The app answers questions from documents or data | [rag-pipelines.md](./references/rag-pipelines.md) - ingestion, chunking, retrieval, generation |
| The app uses tools or takes several reasoning steps | [agent-architectures.md](./references/agent-architectures.md) - ReAct, function calling, plan-and-execute, multi-agent |
| Writing or reviewing prompts inside the app | [prompt-engineering.md](./references/prompt-engineering.md) - templates, versioning, structured output, reasoning models |
| Setting up evals, tracing, cost, or reliability | [llmops-observability.md](./references/llmops-observability.md) - metrics, evaluation, caching, retries, fallbacks |
| Using the team's Azure stack | [azure-stack.md](./references/azure-stack.md) - team defaults |
| Retrieval runs on Azure AI Search | [azure-ai-search.md](./references/azure-ai-search.md) - index design, hybrid queries, permission filters, re-indexing |

## Definition of Done

- [ ] Selected pattern has clear justification (RAG vs. agent vs. fine-tune decision documented)
- [ ] Observability configured: latency, token usage, and error rate metrics defined
- [ ] Fallback strategy exists for LLM provider failures
- [ ] Prompt templates are versioned in source control and covered by evals, not inlined as ad-hoc string literals
- [ ] Cost estimate provided for expected query volume

## Constraints

- Does NOT write production application code or infrastructure configuration. Provides architecture diagrams, decision guidance, and starter prompt/config templates only.
- Does NOT run or report model benchmark results; it designs the evaluation framework only.
- May recommend whether fine-tuning is appropriate versus RAG/agents, but does NOT design fine-tuning procedures or datasets.
- For fine-tuning procedures, model benchmarking, or model selection, state that this is out of scope and direct the user to the `@ai-engineer` agent.
- Does NOT manage infrastructure (consult ops skill)
- Does NOT handle non-LLM ML patterns (classical ML, computer vision, etc.)

## Common Pitfalls

- **Over-engineering RAG**: start with naive RAG before adding reranking, hybrid search, or agentic retrieval.
- **No measurement**: without evals before and after a change, you cannot tell whether it helped.

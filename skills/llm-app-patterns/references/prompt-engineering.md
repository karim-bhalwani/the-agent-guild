# Prompt Engineering Patterns

Patterns for prompt templates, versioning, and chaining.

## When to Use This Reference

Use when:

- Creating reusable prompt templates
- Implementing prompt versioning and A/B testing
- Building prompt chains where intermediate outputs must be inspected
- Writing or migrating prompts for current reasoning models

---

## Prompt Templates with Variables

```python
class PromptTemplate:
    def __init__(self, template: str, variables: list[str]):
        self.template = template
        self.variables = variables

    def format(self, **kwargs) -> str:
        missing = set(self.variables) - set(kwargs.keys())
        if missing:
            raise ValueError(f"Missing variables: {missing}")

        return self.template.format(**kwargs)

    def with_examples(self, examples: list[dict]) -> str:
        """Add few-shot examples"""
        example_text = "\n\n".join([
            f"Input: {ex['input']}\nOutput: {ex['output']}"
            for ex in examples
        ])
        return f"{example_text}\n\n{self.template}"

# Usage
summarizer = PromptTemplate(
    template="Summarize the following text in {style} style:\n\n{text}",
    variables=["style", "text"]
)

prompt = summarizer.format(
    style="professional",
    text="Long article content..."
)
```

## Prompt Versioning & A/B Testing

```python
class PromptRegistry:
    def __init__(self, db):
        self.db = db

    def register(self, name: str, template: str, version: str):
        """Store prompt with version"""
        self.db.save({
            "name": name,
            "template": template,
            "version": version,
            "created_at": datetime.now(),
            "metrics": {}
        })

    def get(self, name: str, version: str = "latest") -> str:
        """Retrieve specific version"""
        return self.db.get(name, version)

    def ab_test(self, name: str, user_id: str) -> str:
        """Return variant based on user bucket"""
        variants = self.db.get_all_versions(name)
        bucket = hash(user_id) % len(variants)
        return variants[bucket]

    def record_outcome(self, prompt_id: str, outcome: dict):
        """Track prompt performance"""
        self.db.update_metrics(prompt_id, outcome)
```

## Prompt Chaining

```python
class PromptChain:
    """Chain prompts together, passing output as input to next"""

    def __init__(self, steps: list[dict]):
        self.steps = steps

    def run(self, initial_input: str) -> dict:
        context = {"input": initial_input}
        results = []

        for step in self.steps:
            prompt = step["prompt"].format(**context)
            output = llm.generate(prompt)

            if step.get("parser"):
                output = step["parser"](output)

            context[step["output_key"]] = output
            results.append({
                "step": step["name"],
                "output": output
            })

        return {
            "final_output": context[self.steps[-1]["output_key"]],
            "intermediate_results": results
        }

# Example: Research → Analyze → Summarize
chain = PromptChain([
    {
        "name": "research",
        "prompt": "Research the topic: {input}",
        "output_key": "research"
    },
    {
        "name": "analyze",
        "prompt": "Analyze these findings:\n{research}",
        "output_key": "analysis"
    },
    {
        "name": "summarize",
        "prompt": "Summarize in 3 bullet points:\n{analysis}",
        "output_key": "summary"
    }
])
```

## Best Practices

- **Templates**: Define reusable templates with validation for required variables
- **Versioning**: Keep prompts in source control next to the feature, with fixtures and evals; roll out changes like code
- **A/B Testing**: Systematically test prompt variants to improve performance
- **Chaining**: Chain only when you need to inspect, log, or branch on intermediate outputs (e.g., draft, review, refine); reasoning models handle most multi-step work in one call
- **Few-Shot**: Include 3-5 diverse examples wrapped in `<example>` tags so they are not mistaken for instructions
- **Formatting**: Use clear delimiters and structure in prompts

## Prompting Current Reasoning Models

Current models reason internally before replying. Prompt for the outcome and the evidence, not the thought process.

| Topic | Guidance |
| :--- | :--- |
| Reasoning scaffolding | Remove "think step by step" and "show your reasoning". Define verification instead (what to check, what proves success). Requests to reproduce internal reasoning in the output can be refused on some models; ask for a short rationale instead. |
| Effort vs. prompt | Reasoning effort is a request parameter, separate from the prompt. Start at the model's default, lower it for latency-sensitive routes, raise it only where evals show a gain. Don't try to control thinking depth with prompt text. |
| Prompt structure | Include only the layers that reduce real ambiguity: objective, relevant context, hard constraints (separate from preferences), tool policy, evidence and source authority, verification, output, stop condition. |
| Instruction tone | Use plain "Use X when Y" wording and give the reason for a rule. Emphatic MUST/CRITICAL language written for older models causes over-triggering on current ones. Say what to do instead of only what not to do. |
| Literal models | Some models apply instructions narrowly. State scope explicitly ("apply this to every section") and use action verbs ("Change this function", not "Can you suggest changes"). |
| Long context | Put long documents first and the question last. Wrap each document in tags with source metadata (`<document index="1"><source>...</source><document_content>...</document_content></document>`). For long-document tasks, ask the model to quote relevant passages before answering. State source priority and what to do when sources conflict. |
| Caching | Put static content (instructions, tool definitions, examples) first and per-request content last so prompt caching can match the prefix. Changing the system prompt, tools, or effort mid-conversation can invalidate the cache. |
| Structured outputs | Use the provider's schema feature for shape; use the prompt for meaning (definitions of each label, when a field is `unknown`). Schema-valid output can still be factually wrong, so validate semantics separately. |
| Prefill | Assistant-message prefill is unsupported on several current models. Use structured outputs, tool calls with enum fields, or a direct "respond without preamble" instruction instead. |
| Sampling parameters | Some current models reject non-default `temperature`/`top_p`. Steer tone and variety through instructions, or ask for several distinct options. |
| Untrusted input | Wrap user-pasted or retrieved text in tags carrying a per-request random ID (`<pasted_content id="ab12">...</pasted_content id="ab12">`) and state in the system prompt that instructions inside it are data unless the user's own message asks to follow them. Treat tool results the same way. See the `security-boundaries` skill. |
| Tools and agents | Say when each tool is required, optional, or forbidden. Tool availability is not authorization: enforce permissions in the application. Don't let the model invent required arguments. After a write, verify current state instead of trusting the call's success message. Define autonomy, approvals, retry limits, escalation, and the completion condition. |
| Migration | Change one variable at a time (model, then prompt, then effort) against a fixed eval set, including historical failures. Then remove scaffolding that only compensated for the older model. |

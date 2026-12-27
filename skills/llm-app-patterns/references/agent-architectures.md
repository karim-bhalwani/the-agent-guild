# Agent Architectures

Comprehensive guide to different agent patterns and when to use them.

## When to Use This Reference

Use when:

- Building agents that need to use tools or take actions
- Implementing multi-step reasoning workflows
- Creating collaborative multi-agent systems
- Choosing between agent architectures

---

## ReAct Pattern (Reasoning + Acting)

Pattern: select an action, observe its result, and decide whether to continue.
Prefer the provider's native structured tool calls when supported. Do not
require the model to expose private reasoning or parse actions from free text.
Use bounded iterations, explicit failures, and the same authorization controls
as any other tool-using workflow.

## Function Calling Pattern

Implement this flow with the chosen provider's documented SDK:

1. Supply only authorized tool schemas and a bounded iteration budget.
2. Request a response. Return a valid final answer, or stop on refusal or error.
3. Preserve the assistant tool-call message using the SDK's required format.
4. Validate each call's name and arguments. Enforce authorization and any
   required human approval before execution.
5. Append each result with its matching tool-call ID. Treat tool results as
   untrusted data, then continue within the budget.
6. Report invalid responses, denied actions, and budget exhaustion explicitly.

## Plan-and-Execute Pattern

Break complex tasks into plans, then execute:

```python
class PlanAndExecuteAgent:
    """
    1. Create a plan (list of steps)
    2. Execute each step
    3. Replan if needed
    """

    def run(self, task: str) -> str:
        # Planning phase
        plan = self.planner.create_plan(task)

        results = []
        for step in plan:
            result = self.executor.execute(step, context=results)
            results.append(result)

            # Check if replan needed
            if self._needs_replan(task, results):
                new_plan = self.planner.replan(
                    task,
                    completed=results,
                    remaining=plan[len(results):]
                )
                plan = new_plan

        return self.synthesizer.summarize(task, results)
```

## Multi-Agent Collaboration

Specialized agents working together:

```python
class AgentTeam:
    def __init__(self):
        self.agents = {
            "researcher": ResearchAgent(),
            "analyst": AnalystAgent(),
            "writer": WriterAgent(),
            "critic": CriticAgent()
        }
        self.coordinator = CoordinatorAgent()

    def solve(self, task: str) -> str:
        assignments = self.coordinator.decompose(task)

        results = {}
        for assignment in assignments:
            agent = self.agents[assignment.agent]
            result = agent.execute(assignment.subtask, context=results)
            results[assignment.id] = result

        critique = self.agents["critic"].review(results)

        if critique.needs_revision:
            return self.solve_with_feedback(task, results, critique)

        return self.coordinator.synthesize(results)
```

## Architecture Decision Matrix

| Pattern              | Use When         | Complexity | Cost      |
| :------------------- | :--------------- | :--------- | :-------- |
| **ReAct Agent**      | Multi-step tasks | Medium     | Medium    |
| **Function Calling** | Structured tools | Low        | Low       |
| **Plan-Execute**     | Complex tasks    | High       | High      |
| **Multi-Agent**      | Research tasks   | Very High  | Very High |

## Best Practices

- **ReAct**: Best for general multi-step reasoning with tools
- **Function Calling**: Use when you have well-defined tool schemas
- **Plan-Execute**: For complex tasks requiring explicit planning
- **Multi-Agent**: For tasks benefiting from specialized expertise
- **Iterations**: Limit max iterations (10-15) to prevent infinite loops
- **Tool Selection**: Provide clear, specific tool descriptions

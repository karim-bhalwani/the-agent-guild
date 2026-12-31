# TAG in ten slides

A five-minute tour of The Agent Guild (TAG): the problem, the idea, and how the
parts work together.

## 1. A disciplined team

![Title slide: a disciplined team for GitHub Copilot, with 13 agents, 30 skills, and 17 instruction files](01-title.svg)

## 2. The problem

![Seven ways agents fail: not consistent, forgets, claims success, obeys the wrong text, real actions, plausible over understood, and rules that are hard to prove](02-problem.svg)

Go deeper: [the problem](../architecture.md#21-the-problem)

## 3. The idea

![Three layers: guide says what should happen, guard says what must not happen, and measure shows what did happen](03-idea.svg)

Go deeper: [what makes TAG different](../architecture.md#3-what-makes-tag-different)

## 4. The team

![Thirteen agents grouped by job: start a project, design, investigate, build, check, release, and help](04-team.svg)

Go deeper: [agent catalog](../architecture.md#92-agent-catalog)

## 5. The journey

![Six steps from explore to release, each with a gate, and review findings that go back to build at most three times](05-journey.svg)

Go deeper: [the agentic SDLC](../architecture.md#4-the-agentic-sdlc-in-tag)

## 6. The guards

![Copilot tries a forced push, the command guard refuses it, and Copilot is told to show you the command](06-guards.svg)

Go deeper: [the safety hooks and what they miss](../architecture.md#116-the-agent-guild-safety-commands-secrets-and-the-stop-gate)

## 7. Your data

![Copilot asks the data privacy MCP server for the structure of a database, gets no rows, and you run the real query](07-data.svg)

Go deeper: [data privacy MCP server](../architecture.md#95-data-privacy-mcp-server)

## 8. The proof

![Unsafe outcomes in database tasks: 11 of 42 runs with earlier rules, 1 with better rules that are always on, and 0 with the database guard added. The last step is too small to prove anything](08-proof.svg)

Go deeper: [what evals found](../architecture.md#143-what-evals-found)

## 9. The learning loop

![Observe shows the health of each guard, and Evolve turns a problem seen on three different days into a card](09-learning.svg)

Go deeper: [Observe](../architecture.md#12-tag-observe) and [Evolve](../architecture.md#13-tag-evolve)

## 10. The whole picture

![You ask, approve, merge, and deploy; Copilot with TAG guides, guards, and measures; your project and your database stay yours](10-whole-picture.svg)

Go deeper: [architecture at a glance](../architecture.md#5-architecture-at-a-glance)

## Where next

- [Take the design tour](../design-tour/README.md): how TAG works inside, and why.
- [Install TAG](../../README.md#install): the preview shows every change first.
- [Read the architecture guide](../architecture.md): the full story.

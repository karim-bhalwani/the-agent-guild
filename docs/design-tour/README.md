# How TAG is designed

Thirteen slides on how The Agent Guild (TAG) works inside, and why we built it
this way. New to TAG? Take the [five-minute tour](../tour/README.md) first.

## 1. From problem to design

![Seven facts about AI agents, the rule that follows from each one, and the part of TAG where you can see it](01-problem-to-design.svg)

Go deeper: [principles](../architecture.md#22-principles-derived-from-the-problem)

## 2. The building blocks

![Agent: who does the work. Skill: how it is done well. Instruction: what applies to this file. Hook: what must never slip. The first three are advice, and the hook is code](02-building-blocks.svg)

Go deeper: [components](../architecture.md#91-anatomy-and-frontmatter)

## 3. What Copilot loads

![Five steps from always loaded to only when needed: core rules, the agent and its skills, rules for the file type, other skills, and reference files](03-what-loads.svg)

Go deeper: [how skills load](../architecture.md#91-anatomy-and-frontmatter)

## 4. One request

![Copilot starts, reads, edits, runs, sees, and finishes. TAG hooks tell, warn, refuse, mask, and hold beside it](04-one-request.svg)

Go deeper: [a full walkthrough](../architecture.md#47-end-to-end-walkthrough)

## 5. Inside the command guard

![The guard asks whether a command is risky and whether something would be lost. Four commands go on, and four similar ones are refused](05-command-guard.svg)

Go deeper: [the command guard and what it misses](../architecture.md#command-guard)

## 6. The stop gate

![Copilot says done, the gate runs your check, and a failure goes back to Copilot, at most three times](06-stop-gate.svg)

Go deeper: [set up the stop gate](../architecture.md#stop-gate-optional)

## 7. Working together

![You start agents, senior-developer may start guardian, and ten agents may start researcher. Each task they hand over has a written work order](07-hand-over.svg)

Go deeper: [the dispatch contract](../architecture.md#102-dispatch-contract-subagent-execution)

## 8. Memory

![Monday's session writes context, decisions, and progress into the repository, and Tuesday's session reads them and continues](08-memory.svg)

Go deeper: [project memory](../architecture.md#103-project-construct-and-session-state)

## 9. How we test an agent

![Copilot does the same task in a made-up project with traps, with and without a change. Code gives each run a score of 2, 1, or 0](09-test-an-agent.svg)

Go deeper: [how evaluations work](../architecture.md#142-how)

## 10. How a rule earns its place

![A clearer rule about secrets was tested. Secrets leaked in 3 of 9 runs before and in 3 of 9 with it, so it was rejected and a hook was built](10-earn-its-place.svg)

Go deeper: [the optimization gate](../architecture.md#144-optimization-gate)

## 11. Observe

![Each hook run writes one line without prompts, code, paths, or passwords. The lines give each hook a status: healthy, warning, critical, or unknown](11-observe.svg)

Go deeper: [TAG Observe](../architecture.md#12-tag-observe)

## 12. Evolve

![A failure becomes a fixed code, and a card after three different days. You decide on a change, and Evolve compares the days before and after it](12-evolve.svg)

Go deeper: [TAG Evolve](../architecture.md#13-tag-evolve)

## 13. The choices we made

![Five decisions, each with what TAG gains and what it gives up](13-choices.svg)

Go deeper: [all trade-offs](../architecture.md#trade-offs-and-second-order-effects)

## Where next

- [Read the architecture guide](../architecture.md): the full design, with every limit.
- [Read the experiment log](../../evals/optimize/EXPERIMENTS.md): the notes behind slide 10.
- [Contribute](../../CONTRIBUTING.md): change TAG, or make it your own.

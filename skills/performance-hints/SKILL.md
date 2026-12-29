---
name: performance-hints
description: "Performance judgement at write time: back-of-envelope estimates, profiling discipline, work avoidance. USE FOR: specs with latency, throughput, or cost targets, or requests to make code faster. DO NOT USE FOR: defect review (use guardian), functional bugs (use systematic-debugging), Spark/dbt (use data-engineering), T-SQL (use data-analyst), or ML tuning (use data-science)."
argument-hint: "[code, design, or performance question]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.3"
  updated: "29-December-2026"
  dependencies: []
---

# Performance Hints Skill

> Version: 2.0.3 | Updated: 29-December-2026 | Architect: Karim Bhalwani | Tiered: core + on-demand references

Performance judgement applies **while code is being written** and to targeted optimization of existing code when requested. Existing review paths (Guardian Phase 3, data-engineer Optimizer, data-analyst Query Optimizer) are reactive by design; this skill covers write-time decisions and requested performance work, not general reactive review.

## Iron Law

> **CHOOSE THE FASTER ALTERNATIVE WHEN THE IMPLEMENTATION REMAINS AS READABLE TO A NEW READER , i.e., no extra abstraction layers, no non-idiomatic constructs, and no reduction in naming clarity are required.**
>
> This is not a licence to micro-optimize everything. It is a rule about the free wins: when two implementations are equally clear, take the cheaper one. When they are not equally clear, measure before trading clarity away.

## Philosophy

Knuth's "premature optimization is the root of all evil" is near-universally quoted without its qualifier. The full sentence: _"We should forget about small efficiencies, say about 97% of the time: premature optimization is the root of all evil. Yet we should not pass up our opportunities in that critical 3%."_ The relevant quote is the other one:

> "In established engineering disciplines a 12% improvement, easily obtained, is never considered marginal; and I believe the same viewpoint should prevail in software engineering."

### Why "write it simply, optimize later" fails

1. **Flat profile** - performance lost evenly across the whole system leaves no hotspot to attack, which is the hardest case to fix.
2. **Library users pay** - the people who hit the problem are the ones least able to fix it, and they must negotiate with your team to get it changed.
3. **Heavy use freezes design** - a system in production is far harder to change than one being written.
4. **Expensive workarounds** - teams overprovision or over-replicate instead of fixing the cause.

### How much should this code care?

| Code type                         | Performance attention                                                                                                                                                                                                                                                                |
| --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Test code                         | Asymptotic complexity only; keep suite runtime low                                                                                                                                                                                                                                   |
| Application code                  | Hot path = code executed per request, per record, or inside a loop whose iteration count scales with input size. Setup/init = code executed once per process or per deployment. If the user has not stated which applies and it is not evident from the code, ask before optimizing. |
| Library code used by many callers | Highest care; you cannot know how sensitive it will become                                                                                                                                                                                                                           |

If the code serves multiple roles (e.g., a utility used in both tests and production), apply the highest-care category that applies.

## Reference Routing

Consult the reference matching the task. Load one, not all.
If the task spans more than one row, load the reference for the earliest applicable row in the table (estimate -> measure -> avoid work) first, and load a second reference only after completing that step.

| Task                                                                                     | Reference                                                                           |
| ---------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------- |
| Back-of-envelope estimation, cost/feasibility of a design, "will this meet the target?"  | [when-estimating.md](./references/when-estimating.md)                               |
| Profiling, benchmarking, "why is this slow?", flat profiles, vetting a measured speedup  | [when-measuring.md](./references/when-measuring.md)                                 |
| Making existing code faster: fast paths, precompute, defer, cache, batching, parallelism | [when-avoiding-unnecessary-work.md](./references/when-avoiding-unnecessary-work.md) |

## Quick Reference

### Latency Numbers

Rough costs for back-of-envelope work. Order of magnitude is what matters, not precision.

```text
L1 cache reference                             0.5 ns
L2 cache reference                             3 ns
Branch mispredict                              5 ns
Mutex lock/unlock (uncontended)               15 ns
Main memory reference                         50 ns
Compress 1K bytes with Snappy              1,000 ns
Read 4KB from SSD                         20,000 ns
Round trip within same datacenter         50,000 ns
Read 1MB sequentially from memory         64,000 ns
Read 1MB over 100 Gbps network           100,000 ns
Read 1MB from SSD                      1,000,000 ns
Disk seek                              5,000,000 ns
Read 1MB sequentially from disk       10,000,000 ns
Send packet CA -> Netherlands -> CA  150,000,000 ns
```

Track the equivalent numbers for your own stack (point read from the warehouse, a Cloud service call, one Spark shuffle stage). Without them, no honest estimate is possible.

### Common Bottlenecks

| Symptom                         | Pattern                              | Fix                                               |
| ------------------------------- | ------------------------------------ | ------------------------------------------------- |
| Sequential I/O latency          | `for` loop with `await` inside       | Gather and run concurrently                       |
| Connection churn                | New HTTP/DB client per request       | Share one pooled client                           |
| N+1 queries                     | DB call inside a loop                | One batched/joined query                          |
| Repeated identical work         | Same computation per iteration       | Hoist out of the loop, or cache                   |
| Allocation pressure             | Object constructed inside a hot loop | Pre-allocate or reuse                             |
| Over-general code on a hot path | Regex where a prefix match suffices  | Specialize the call site                          |
| Lock contention                 | One coarse mutex under load          | Shard the structure, shorten the critical section |

## Applying This

1. **Classify the code** (test / application hot path / library) using the table above. For application code that is not hot, do not pursue speculative optimization; still apply requested changes and obvious readability-neutral free wins.
2. **Estimate before implementing** when picking between designs with different cost profiles. Discard alternatives on paper rather than in code.
3. **Take the free wins** while writing: batch instead of loop, hoist invariants, pre-size containers, share clients.
4. **Do not trade readability without evidence.** Anything that costs clarity requires a measurement, not an intuition.
5. **Record the baseline** so the change is falsifiable and regressions are detectable later.
6. **Vet every measured claim** with the 7-question Benchmark Checklist in [when-measuring.md](./references/when-measuring.md) (limiter, tuning, limits, errors, repeatability, relevance, work happened) before reporting a speedup, regression, or winner.

## Constraints

- Does NOT replace measurement. Estimates rank alternatives; they do not prove an improvement.
- Does NOT authorize speculative rewrites of code that is not on a hot path.
- Does NOT cover cluster-level tuning (partitioning strategy, replication, consensus, sharding topology, Spark/cluster configuration) or ML-accelerator tuning. Reducing the number or cost of remote calls from a single service IS in scope.
- Language-specific container and memory-layout advice is deliberately out of scope; the principles here are language-agnostic.

## Verification

- Record the representative workload, environment, metric, and baseline before optimizing.
- Replay the same workload after the change and report both the measured improvement and any regression in correctness or resource use.
- Reject the optimization if the result is within measurement noise or the behavioral invariant no longer holds.

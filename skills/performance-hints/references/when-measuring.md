# When Measuring

> Deep-dive reference. Loaded on demand for profiling, benchmarking, and flat-profile situations.

Measurement is the primary tool for performance work. Estimates rank alternatives; only measurement proves an improvement. No performance claim ships without profiling data behind it.

## Profiling Discipline

- **Build with optimization flags AND debugging symbols.** Profiling a debug build measures the debug build, not the product.
- **Write a microbenchmark covering the code under change.** It shortens the iteration loop, verifies the improvement is real, and guards against future regressions.
- **Know the microbenchmark's limits.** A benchmark that fits entirely in cache, or that the compiler can partly eliminate as dead code, will report improvements that do not exist in the full system. Confirm wins at the system level before claiming them.
- **Watch for lock contention masking as idleness.** Contention lowers CPU usage, so a contended system can look under-utilized in a CPU profile. Use a contention profile.
- **Profile unfamiliar code to learn it.** The dynamic call graph shows what actually happens at runtime, which is often faster to absorb than reading the source.

## Baseline Protocol

1. Record the baseline measurement **before** any change, including the machine, input, and build configuration.
2. Make one change at a time.
3. Re-measure under identical conditions.
4. Report the delta with the conditions attached. A number without its conditions is not evidence.

## Benchmark Checklist (Before Reporting a Number)

Run this before reporting or acting on any measured speedup, regression, or option comparison. Answer each question with evidence from a run, not from reading the code. First write the exact claim you expect to ship ("export p50 is 30% faster on the 60k-row dataset"); the questions test that sentence. Check machine load and core count before running; if the machine is busy and you cannot stop the noise, interleave the sides and say so.

1. **Why not double? (limiter)** Name what bounds the result: CPU, I/O wait, lock contention, network, or the load generator itself. Profile in a separate run you do not report, since profilers slow the work. If a change did not move the number, the limiter explains why.
2. **Was it tuned?** Run every side as production runs it: release builds, production flags, pools, batching, cache warmth, versions, and data. If one side runs on defaults, you compared configurations, not implementations; tune and re-measure before picking a winner.
3. **Did it break limits?** Do the arithmetic against disk and network bandwidth, cores times cost per operation, and Amdahl's bound: removing a piece that takes 10% of the run can save at most about 11%. A result past a physical limit measured a cache, a no-op, or a bug.
4. **Did it error?** Count failures and non-success responses, and check outputs are correct, not just present. Fast rejections and slow retries both distort timings. Add an error count if the harness lacks one.
5. **Does it reproduce?** Run each side at least 5 times, alternating (A, B, A, B) so warmup and drift favor neither. Report median and range. A gap smaller than run-to-run variation is no measurable difference.
6. **Does it matter?** Next to any micro result, measure the end-to-end path a user or pipeline waits on, with realistic data size and concurrency, and report the micro result as a share of the whole.
7. **Did the work happen?** Confirm the timed region did the work: rows written, bytes read, requests served, results consumed. Lazy evaluation (unconsumed generators, unawaited promises, Spark actions never triggered) and timeouts produce numbers for work that never ran.

For a quick ballpark the user explicitly asked for, one run is acceptable if questions 4 and 7 are still checked and the report says it is one run. A choice between options is never a ballpark.

Call the verdict **inconclusive** when you cannot name the limiter, when a side ran untuned, or when questions 4 and 7 were not checked. Name the gap.

Adapted from the `benchmark-checklist` skill in [pstack](https://github.com/backnotprop/pstack) by Lauren Tan, MIT License.

## When the Profile Is Flat

A flat profile with no obvious contributor usually means the low-hanging fruit is gone. Options, roughly in order of payoff:

1. **Accumulate small wins.** Twenty separate 1% improvements are a ~18% improvement. This is where stable microbenchmarks pay for themselves, since each individual change is too small to see otherwise.
2. **Look higher in the call stack.** A flame graph shows loops near the top of the stack. Restructuring the caller often removes per-item work entirely (for example, building a structure in one bulk pass instead of incrementally per element).
3. **Look for structural change, not micro-optimization.** Ask whether the algorithm or the data flow is right before shaving instructions.
4. **Find over-general code.** A regex where a prefix match suffices, a general serializer where a fixed format would do. Specializing the call site is often a large win for little code.
5. **Reduce allocation count.** Take an allocation profile and attack the largest contributor. This cuts allocator/GC time directly, and usually cache misses too, since separate allocations tend to land on separate cache lines.
6. **Gather hardware-counter profiles.** These reveal cache-miss and branch-misprediction hotspots that a time-based CPU profile cannot show.

## Reporting

State what was measured, on what, and how much it moved:

```markdown
**Baseline**: <metric> = <value> (<machine / input / build>)
**Change**: <one-sentence description>
**Result**: <metric> = <value> (<delta>)
**Method**: <profiler or benchmark used, number of runs>
**Verdict**: faster / slower / no measurable difference / inconclusive
**Runs and range**: <runs per side, median, min to max>
**Limiter**: <what bounds the result>
**Checklist**: errors counted (Q4) yes/no; work confirmed (Q7) yes/no
```

Anything without a baseline is an assertion, not a result.

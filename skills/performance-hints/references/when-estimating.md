# When Estimating

> Deep-dive reference. Loaded on demand for back-of-envelope calculations and design feasibility checks.

Use this when choosing between designs with different cost profiles, or when a spec states a numeric target and you need to know whether the proposed approach can meet it. The goal is to discard bad alternatives on paper, before implementing them.

## Method

1. **Count the expensive operations.** How many disk seeks, network round trips, bytes transferred, allocations, comparisons? Ignore anything cheap by two or more orders of magnitude.
2. **Multiply each by its rough cost** using the latency table in SKILL.md, plus your own stack's numbers.
3. **Sum for resource usage.** That is the total work.
4. **Adjust for concurrency if you want latency.** Overlapping costs do not add; parallel work divides by the degree of parallelism, ignoring variance.

Order of magnitude is the deliverable. If two designs land within 2x of each other, the estimate does not decide it; pick on clarity and measure later.

## Worked Example: Quicksort a Billion 4-Byte Numbers

Quicksort makes roughly log(N) passes over an array of size N, streaming the array through cache and comparing each element to a pivot.

| Cost               | Calculation                                                 | Total       |
| ------------------ | ----------------------------------------------------------- | ----------- |
| Memory bandwidth   | 4 GB array, ~16 GB/s per core = 0.25 s per pass, ~30 passes | ~7.5 s      |
| Branch mispredicts | N·log(N) = ~30B comparisons, half mispredicted, 5 ns each   | ~75 s       |
| **Estimate**       |                                                             | **~82.5 s** |

The dominant cost is branch misprediction, not memory. That single conclusion redirects the whole optimization effort, and it took no code to reach.

Refinement, if needed: a 32 MB L3 cache holds 2^23 numbers, so the final ~22 passes operate in cache. Memory transfer drops from ~7.5 s to ~2.5 s. Note this barely moves the total, which confirms the refinement was not worth doing. Knowing when to stop refining is part of the skill.

## Worked Example: Web Page with 30 Image Thumbnails

Original images ~1 MB each, stored on disk.

| Design                  | Calculation                           | Latency                    |
| ----------------------- | ------------------------------------- | -------------------------- |
| Serial reads from disk  | 30 x (5 ms seek + 10 ms transfer)     | ~450 ms                    |
| Parallel across K disks | Same total work, latency divided by K | ~15 ms on a distributed FS |
| Serial reads from SSD   | 30 x (20 µs + 1 ms)                   | ~30 ms                     |

Two structural insights fall out immediately: parallelism buys ~30x here, and moving to SSD buys ~15x without any concurrency complexity. Neither required writing the feature first.

## Rules of Thumb

- **Resource usage and latency are different questions.** Parallelism reduces latency while leaving total resource cost unchanged, and may increase it.
- **One dominant term is normal.** Find it, and ignore anything more than ~10x smaller.
- **Unknown costs invalidate the estimate.** If you do not know what a point read from your database costs, measure that one number first; the rest of the estimate is worthless without it.
- **State the assumptions.** An estimate whose inputs are not written down cannot be checked or corrected by anyone else.

## Output Format

When reporting an estimate, give the table, the dominant term, and the verdict:

```markdown
**Estimate**: <total>, dominated by <term> (<share>)
**Assumptions**: <list of input costs used>
**Verdict**: meets / does not meet the <target> stated in SPEC.md Section 7 (Performance Requirements)
```

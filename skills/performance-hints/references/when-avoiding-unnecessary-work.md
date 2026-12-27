# When Avoiding Unnecessary Work

> Deep-dive reference. Loaded on demand when making existing code faster.

The highest-yield category of optimization is not doing work at all. These patterns are language-agnostic and apply equally to application code, pipelines, and services.

## Algorithmic Improvement First

The largest wins come from complexity changes: O(N²) to O(N log N) or O(N), or removing potential exponential behaviour. These opportunities are rare in mature code but common in new code. Before applying any pattern below, confirm the algorithm and data structure are right. A well-chosen hash lookup beats every micro-optimization applied to a linear scan.

## Fast Paths for Common Cases

Code is usually written to handle all cases uniformly, but a small subset is often far more common and far simpler. Structure the code so the common case is short and direct, and the rare case falls through to the general path.

Keep the fast path genuinely simple. A fast path that grows to cover several cases stops being fast and becomes a second implementation to maintain.

## Precompute Once

Compute invariant information a single time instead of per call or per element. A lookup table built once at startup replaces repeated computation forever after.

Validate malformed input at module boundaries rather than re-checking the same condition at every internal layer.

## Hoist Work Out of Loops

Anything invariant across iterations belongs outside the loop: bounds computation, configuration lookups, compiled patterns, format strings.

Objects declared inside a loop are reconstructed every iteration, paying construction, destruction, and regrowth costs each time. Hoisting the declaration lets the object reuse its already-allocated capacity.

Caveat: reusable buffers grow to the largest size ever stored and hold that memory. For long-running loops, periodically reconstruct the buffer to release it.

## Defer Until Needed

Do not compute eagerly what may never be used. Deferring an expensive lookup until the branch that needs it, or computing statistics on demand rather than maintaining them continuously, can eliminate the cost entirely for most calls.

Related: do not pre-allocate for the worst case when the common case is far smaller.

## Specialize the Call Site

A performance-sensitive caller rarely needs the full generality of a general-purpose library. Replacing a regex with a prefix match, or a general formatter with direct string construction, is often several times faster for a few lines of code.

## Cache Repeated Work

When the same input produces the same output repeatedly, cache it. Key on something cheap to compute (a fingerprint or identifier) rather than on the full input.

Caveats: a cache adds an invalidation problem and a memory cost. Only add one where the hit rate justifies both, and where staleness is acceptable or explicitly handled.

## Batch and Bulk Operations

Handle many items per call rather than one at a time. This amortizes fixed per-call overhead (locking, boundary crossings, network round trips, query planning) across the batch and often enables a better algorithm on the batch as a whole.

This is the single most common fix for the N+1 pattern: one loop of individual calls becomes one bulk call.

Where callers cannot easily be changed to use a bulk interface, use the bulk operation internally and serve subsequent individual calls from the cached result.

## Reduce Instrumentation Cost on Hot Paths

Statistics and logging are valuable but not free. On a hot path:

- Drop statistics that nobody uses.
- Sample rather than recording every event, and lower the sampling rate when the signal permits.
- Consider removing logging entirely from the hottest paths. Even a disabled log statement costs a load and a comparison, and its presence can inhibit optimization.

## Parallelism and Synchronization

- **Parallelize batches, not items.** Per-item parallel dispatch pays coordination cost per item and usually loses. Partition into batches first.
- **Parallelism does not always help.** If CPU is already saturated or memory bandwidth is the limit, it can make things worse. Measure.
- **Keep critical sections short.** Never perform I/O, a network call, or file access while holding a lock. Watch for expensive destructors running before the lock releases.
- **Amortize lock acquisition.** Acquire once for a batch of work rather than per item, but only where this does not increase contention.
- **Shard contended structures.** Split a hot structure into independently locked shards, provided there are no cross-shard invariants. Be careful that the bits used for shard selection are not reused later for another distribution-sensitive purpose.
- **Prefer high-level abstractions to hand-rolled atomics.** Direct atomic manipulation is easy to get subtly wrong.

## Applying These

Work through in this order, stopping as soon as the target is met:

1. Fix the algorithm or data structure.
2. Remove work: fast paths, precompute, hoist, defer.
3. Batch what remains.
4. Cache what is still repeated.
5. Parallelize what is left, if there is headroom.
6. Only then consider anything that costs readability, and only with a measurement to justify it.

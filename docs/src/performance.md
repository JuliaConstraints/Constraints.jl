# Performance

## Reuse the evaluation state

For `all_different`, the invariant maintains counts of values and the
number of excess occurrences. With one or two replacements it computes
the change in that number directly. The second replacement accounts for the
first, even when both refer to the same value. Prospective keys do not
enter the frequency table.

```@example sweep
using Constraints

function preview_batch(state)
    total = 0.0
    for k in 65:10064
        changes = (InvariantChange(1, 1, k), InvariantChange(2, 2, k))
        total += candidate_value(state, changes)
    end
    return total
end

cost = concept_penalty(:all_different, concept(USUAL_CONSTRAINTS[:all_different]))
state = initialize_invariant(cost, collect(1:64))
@assert preview_batch(state) == 10000.0
@assert invariant_value(state) == 0.0
@allocated preview_batch(state)
```

Each prospective pair introduces a duplicate. Warm up before measuring and
keep the input construction outside the measurement. The integer example
targets zero bytes after compilation. The observed count depends on the
Julia build and instrumentation.

## Limits and ownership

- Larger batches may temporarily modify and restore the counts. With
  `Vector{Int}` inputs, a preallocated frequency table reuses vacated slots
  for commits and rollbacks. The initial storage is proportional to the
  assignment length, even when many keys coincide. Rebuilding with a larger
  assignment can grow that table. Other key types use a dictionary that
  may rehash when new values appear.
- For ordinary `all_different` checks on a `Vector{Int}` without exceptions,
  just call the predicate. Small or strictly increasing vectors need no
  table. Other inputs of this type reuse a private table per Julia task
  and size class. The first call in a class may allocate. The task retains
  the tables until it ends, with total storage proportional to its largest
  input. Checks rescan the vector, so edits between calls are safe.
- Other element types, custom functions and key hashing may allocate.
- Maintain one mutable state per independent search. Avoid concurrent calls
  on the same state, including previews that may use temporary mutations.
- The frequency table is internal. Use the evaluation functions to access
  scores. The `X` keyword has evaluator-specific semantics and does not
  provide external storage for the AllDifferent table.

## Reproduce the scenarios

From the repository root, instantiate the isolated performance project
and run the catalog with a single worker thread per collector.

```sh
julia --project=perf -e 'using Pkg; Pkg.instantiate()'
julia --project=perf -e 'using PerfChecker; cases = load_scenario_catalog("perf/scenarios.toml"); runs = run_scenarios(cases; project="perf", samples=3, threads=1); @assert all(bundle_passed, runs)'
```

The suite compares stateless scoring, single and double previews, and
commit followed by rollback. Each scenario checks the score and final
state. The stateless scenario samples allocation stacks at 0.1% to bound
profiler memory. Byte counts are measured separately.

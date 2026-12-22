# Evaluating moves

An invariant holds the evaluation state for one ordered list of values.
Initialize it once per independent search. The implementation supplies its
own working storage.

## Preview, accept and undo

```@example moves
using Constraints

cost = concept_penalty(:all_different, concept(USUAL_CONSTRAINTS[:all_different]))
slots = [1, 2, 2]
state = initialize_invariant(cost, slots)
@assert supports_incremental(state)
move = InvariantChange(3, 2, 3)
@assert candidate_value(state, move) == 0.0
@assert invariant_value(state) == 1.0
@assert commit_changes!(state, move) == 0.0
@assert slots == [1, 2, 2]
@assert rollback_changes!(state, move) == 1.0
invariant_value(state)
```

The position is local to this constraint. The second argument is the actual
current value at that position. The caller keeps its assignment in sync when
accepting a move. A preview needs no rollback. To undo a commit, pass the
original move once, without reversing its old and new values.

## Evaluate a sequence

The second change below revisits the first position. Its old value is the
one produced by the preceding change. A tuple or vector describes moves
in application order. Rollback reverses that order internally.

```@example moves
moves = (InvariantChange(3, 2, 1), InvariantChange(3, 1, 4))
@assert candidate_value(state, moves) == cost([1, 2, 4])
@assert commit_changes!(state, moves) == 0.0
@assert rollback_changes!(state, moves) == 1.0
rebuild_invariant!(state, [2, 3, 4])
```

Use a rebuild when an external change makes the old values unreliable.
Incorrect old values may raise an exception or produce a wrong score.
After a failed mutation, rebuild from a known assignment before continuing.

## Ignore an unassigned slot

```@example moves
partial = initialize_invariant(cost, [0, 0, 1]; vals = [0])
@assert invariant_value(partial) == 0.0
candidate_value(partial, InvariantChange(1, 0, 1))
```

Here zero is exempt from the uniqueness check. Assigning the first activity
to slot one introduces a clash.

## Supply a custom cost

```@example custom
using Constraints

distance(x; target) = abs(sum(x) - target)
bound = bind_penalty(distance; target = 6)
state = initialize_invariant(bound, [1, 2, 3])
@assert !supports_incremental(state)
@assert candidate_value(state, InvariantChange(1, 1, 4)) == 3.0
invariant_value(state)
```

The generic fallback keeps a local assignment and recomputes the cost.
Write callbacks that read their input without mutating it or retaining
references to temporary values.

### Reuse storage in a callback

If the cost needs scratch space, pass it once as `X`. Here each preview
overwrites the deviations, even when the move is rejected.

```@example scratch
using Constraints
function deviation(x; X, target)
    X .= abs.(x .- target)
    return sum(X)
end
slots = [1, 2, 3]
scratch = similar(slots)
state = initialize_invariant(deviation, slots; X = scratch, target = [1, 2, 4])
@assert candidate_value(state, InvariantChange(3, 3, 4)) == 0
@assert scratch == [0, 0, 0]
@assert invariant_value(state) == 1
```

The fallback copies the assignment and retains the supplied buffer and
parameter arrays by reference. Keep the target fixed and give each
concurrent search its own scratch space. A preview restores the assignment
but leaves scratch holding the most recent calculation.

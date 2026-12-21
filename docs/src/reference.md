# Evaluation API

## Predicates and costs

```@docs
Constraints.Constraint
Constraints.concept
Constraints.ConceptPenalty
Constraints.penalty_f
Constraints.concept_penalty
Constraints.make_penalty
```

## Invariant types

```@docs
Constraints.AbstractInvariant
Constraints.InvariantChange
Constraints.BoundPenalty
```

## Operations

| Call | Effect |
|:-----|:-------|
| `bind_penalty(f; parameters...)` | Bind keyword arguments for later evaluations. |
| `initialize_invariant(f, values; parameters...)` | Create state for the ordered input values. |
| `supports_incremental(state)` | Check whether this evaluation uses incremental updates. |
| `invariant_value(state)` | Read the committed score. |
| `candidate_value(state, changes)` | Preview a score without committing the changes. |
| `commit_changes!(state, changes)` | Apply changes and return the new score. |
| `rollback_changes!(state, changes)` | Undo previously committed changes and return the restored score. |
| `rebuild_invariant!(state, values)` | Recompute state from a complete assignment. |
| `synchronize_invariant!(state, values, current)` | Supply an assignment and its known score. Some implementations rebuild while others trust the supplied score. |

A change may be a single `InvariantChange(position, old, new)`, a tuple or
a vector of changes. Supply old and new values of the same type. The caller
must supply a consistent score when synchronizing.

## Penalty library API

See [Penalty libraries](@ref) for registration, selection, and persistence.

```@docs
Constraints.PenaltyLibrary
Constraints.register_penalty!
Constraints.select_penalty
Constraints.save_penalties
Constraints.load_penalties
```

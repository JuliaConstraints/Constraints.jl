# Constraints.jl

Constraints.jl evaluates assignments against constraints. Use a Boolean
predicate to check feasibility, a numeric penalty to compare assignments, or an
invariant to evaluate repeated changes. All three work without a solver.

## Installation

In an environment with the appropriate registry for your release, enter
Julia's package mode with `]` and run `add Constraints`. These examples
describe the development version.

## Check a schedule

Three activities must start in different time slots. Each entry in the vector
is the slot assigned to one activity.

```@example schedule
using Constraints

rule = USUAL_CONSTRAINTS[:all_different]
feasible = concept(rule)
cost = penalty_f(rule)
slots = [1, 2, 2]
@assert !feasible(slots)
@assert feasible([1, 2, 3])
(cost(slots), cost([1, 2, 3]))
```

A Boolean predicate distinguishes feasible and infeasible assignments.
A constraint's default penalty can have its own scoring convention. To charge
exactly five units for any violation, build a fixed penalty explicitly.

```@example schedule
charge = concept_penalty(:all_different, feasible; penalty = 5)
@assert charge([1, 1, 1]) == charge(slots) == 5.0
@assert charge([1, 2, 3]) == 0.0
charge(slots)
```

The cost is five even if several pairs clash. For repeated local changes,
continue to [Evaluating moves](@ref). See [Performance](@ref) for memory
ownership and [Evaluation API](@ref) for the corresponding functions.

## Penalty libraries

A `PenaltyLibrary` keeps choices local to a model preparation. Registering an
entry does not change global defaults or another library. Reference profiles
and portable compositions can be persisted; opaque Julia functions can be used
in memory but are rejected by `save_penalties`.

```@example penalty_library
using Constraints

library = PenaltyLibrary()
profile = penalty_profile(:all_different, :repair)
register_penalty!(library, profile; arity=3, preferred=true)

entry = select_penalty(library, :all_different; arity=3)
@assert entry.evaluator === profile
@assert select_penalty(library, :all_different; arity=2) === nothing

mktempdir() do directory
    path = joinpath(directory, "penalties.toml")
    save_penalties(path, library)
    restored = load_penalties(path)
    @assert select_penalty(restored, :all_different; arity=3).evaluator === profile
end
```

Selection matches semantic identity and version, variant, parameter signature,
arity, and domain. Use `name=` to require a compatible entry or `policy=` to
choose among the matches. An explicitly named incompatible entry fails. With
no applicable preference or policy, selection returns `nothing` and leaves the
native default unchanged. Learned and user-supplied scores default to
`exactness=:surrogate`; `require_exact=true` filters them out. A surrogate can
guide search but cannot certify satisfaction: keep checking the original
Boolean predicate.

Register a portable composition as
`register_penalty!(library, id, name, composition; ...)`; the same selection
and save/load calls apply. Its structure is stored as versioned data rather
than Julia code. The ConstraintLearning guide shows a learned composition
validated on held-out inputs. The corresponding functions are listed in
[Evaluation API](@ref).

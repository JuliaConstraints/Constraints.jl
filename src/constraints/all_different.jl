#!SECTION - all_different

const description_all_different = """
Global constraint ensuring that the values in `x` are all different.
"""

"""
    xcsp_all_different(list::Vector{Int})

Return `true` if all the values of `list` are different, `false` otherwise.

## Arguments
- `list::Vector{Int}`: list of values to check.

## Variants
- `:all_different`: $description_all_different
```julia
concept(:all_different, x; vals)
concept(:all_different)(x; vals)
```

## Examples
```julia
c = concept(:all_different)

c([1, 2, 3, 4])
c([1, 2, 3, 1])
c([1, 0, 0, 4]; vals=[0])
c([1, 0, 0, 1]; vals=[0])
```
"""
xcsp_all_different(list, ::Nothing) = allunique(list)

function xcsp_all_different(list, except)
    return xcsp_all_different(list = Iterators.filter(x -> x ∉ except[:, 1], list))
end

xcsp_all_different(; list, except = nothing) = xcsp_all_different(list, except)

@usual concept_all_different(x; vals = nothing) = xcsp_all_different(
    list = x, except = vals)

# At most one key per assigned variable. Keep the table at most half full
# and close deletion gaps instead of accumulating tombstones during search.
mutable struct _IntFrequencies <: AbstractDict{Int, Int}
    slots::Vector{Pair{Int, Int}}
    used::Int
end

_IntFrequencies(n::Int) = _IntFrequencies(fill(0 => 0, nextpow(2, max(4, 3n))), 0)
Base.length(table::_IntFrequencies) = table.used
Base.copy(table::_IntFrequencies) = _IntFrequencies(copy(table.slots), table.used)

function Base.iterate(table::_IntFrequencies, index::Int = 1)
    while index <= length(table.slots)
        entry = table.slots[index]
        !iszero(entry.second) && return (entry, index + 1)
        index += 1
    end
    return nothing
end

@inline _bucket(key, mask) = Int(hash(key) & UInt(mask)) + 1
@inline _next_bucket(index, mask) = (index & mask) + 1

@inline function _frequency_slot(slots, key)
    mask = length(slots) - 1
    index = _bucket(key, mask)
    while true
        entry = @inbounds slots[index]
        (iszero(entry.second) || isequal(entry.first, key)) && return index
        index = _next_bucket(index, mask)
    end
end

@inline function Base.get(table::_IntFrequencies, key, default)
    index = _frequency_slot(table.slots, key)
    count = @inbounds table.slots[index].second
    return iszero(count) ? default : count
end

function Base.getindex(table::_IntFrequencies, key)
    count = get(table, key, 0)
    iszero(count) && throw(KeyError(key))
    return count
end

function Base.empty!(table::_IntFrequencies)
    fill!(table.slots, 0 => 0)
    table.used = 0
    return table
end

function _grow_counts!(table::_IntFrequencies)
    slots = fill(0 => 0, 2 * length(table.slots))
    for entry in table
        slots[_frequency_slot(slots, entry.first)] = entry
    end
    table.slots = slots
end

@inline function _increment_count!(table::_IntFrequencies, value)
    key = convert(Int, value)
    index = _frequency_slot(table.slots, key)
    count = @inbounds table.slots[index].second
    if iszero(count)
        if 2 * table.used >= length(table.slots)
            _grow_counts!(table)
            index = _frequency_slot(table.slots, key)
        end
        table.used += 1
    end
    @inbounds table.slots[index] = key => count + 1
    return count
end

function xcsp_all_different(list::Vector{Int}, ::Nothing)
    length(list) <= 16 && return allunique(list)
    # Strictly increasing inputs need no scratch space.
    i = 2
    while i <= length(list) && list[i - 1] < list[i]
        i += 1
    end
    i > length(list) && return true

    # A concrete Int vector invokes no user callbacks during the scan.
    # Separate size classes keep small checks cheap after a large one.
    cache = get!(Vector{Union{Nothing, _IntFrequencies}}, task_local_storage(),
        _IntFrequencies)::Vector{Union{Nothing, _IntFrequencies}}
    index = 8 * sizeof(Int) - leading_zeros(length(list))
    while length(cache) < index
        push!(cache, nothing)
    end
    counts = cache[index]
    if isnothing(counts)
        counts = cache[index] = _IntFrequencies(length(list))
    end
    empty!(counts)
    for value in list
        iszero(_increment_count!(counts, value)) || return false
    end
    return true
end

@inline function _decrement_count!(table::_IntFrequencies, value)
    slots = table.slots
    hole = _frequency_slot(slots, value)
    entry = @inbounds slots[hole]
    iszero(entry.second) && throw(KeyError(value))
    if entry.second > 1
        @inbounds slots[hole] = entry.first => entry.second - 1
        return entry.second
    end
    mask = length(slots) - 1
    index = _next_bucket(hole, mask)
    while true
        next = @inbounds slots[index]
        iszero(next.second) && break
        home = _bucket(next.first, mask)
        # Move a key only if its probe sequence crossed the vacated slot.
        if ((hole - home) & mask) < ((index - home) & mask)
            @inbounds slots[hole] = next
            hole = index
        end
        index = _next_bucket(index, mask)
    end
    @inbounds slots[hole] = 0 => 0
    table.used -= 1
    return 1
end

@inline function _increment_count!(counts::Dict, value)
    count = get(counts, value, 0)
    counts[value] = count + 1
    return count
end

@inline function _decrement_count!(counts::Dict, value)
    count = counts[value]
    if count == 1
        delete!(counts, value)
    else
        counts[value] = count - 1
    end
    return count
end

mutable struct AllDifferentInvariant{T, I <: AbstractSet{T}, D <: AbstractDict{T, Int}} <:
               AbstractInvariant
    counts::D
    ignored::I
    duplicates::Int
end

supports_incremental(::ConceptPenalty{:all_different, F, P, Val{true}}) where {F, P} = true

function _ignored_values(::Type{T}, ::Nothing) where {T}
    return Set{T}()
end

function _ignored_values(::Type{T}, values) where {T}
    ignored = Set{T}()
    for value in values[:, 1]
        push!(ignored, value)
    end
    return ignored
end

function initialize_invariant(
        ::ConceptPenalty{:all_different, F, P, Val{true}}, values; X = nothing, vals = nothing) where {
        F, P}
    T = eltype(values)
    ignored = _ignored_values(T, vals)
    counts = T === Int && values isa AbstractVector ? _IntFrequencies(length(values)) :
             Dict{T, Int}()
    duplicates = 0
    for value in values
        value in ignored && continue
        duplicates += !iszero(_increment_count!(counts, value))
    end
    return AllDifferentInvariant(counts, ignored, duplicates)
end

invariant_value(invariant::AllDifferentInvariant) = Float64(!iszero(invariant.duplicates))

@inline function _remove_value!(invariant::AllDifferentInvariant, value)
    value in invariant.ignored && return nothing
    invariant.duplicates -= _decrement_count!(invariant.counts, value) > 1
    return nothing
end

@inline function _add_value!(invariant::AllDifferentInvariant, value)
    value in invariant.ignored && return nothing
    invariant.duplicates += !iszero(_increment_count!(invariant.counts, value))
    return nothing
end

@inline function _apply_change!(invariant::AllDifferentInvariant, change::InvariantChange)
    isequal(change.old_value, change.new_value) && return nothing
    _remove_value!(invariant, change.old_value)
    _add_value!(invariant, change.new_value)
    return nothing
end

@inline function _revert_change!(invariant::AllDifferentInvariant, change::InvariantChange)
    isequal(change.old_value, change.new_value) && return nothing
    _remove_value!(invariant, change.new_value)
    _add_value!(invariant, change.old_value)
    return nothing
end

# Compute multiplicities after a prospective replacement without inserting
# speculative keys. Counts for ignored values are never queried.
@inline function _prospective_count(counts, value, previous)
    count = get(counts, value, 0)
    isnothing(previous) && return count
    return count - isequal(value, previous.old_value) + isequal(value, previous.new_value)
end

@inline function _duplicate_delta(invariant::AllDifferentInvariant, change, previous)
    old, new = change.old_value, change.new_value
    isequal(old, new) && return 0
    delta = 0
    if old ∉ invariant.ignored
        count = _prospective_count(invariant.counts, old, previous)
        iszero(count) && throw(KeyError(old))
        delta -= count > 1
    end
    if new ∉ invariant.ignored
        delta += _prospective_count(invariant.counts, new, previous) > 0
    end
    return delta
end

@inline function candidate_value(invariant::AllDifferentInvariant, change::InvariantChange)
    return Float64(!iszero(invariant.duplicates +
                           _duplicate_delta(invariant, change, nothing)))
end

function candidate_value(
        invariant::AllDifferentInvariant, changes::Union{Tuple, AbstractVector})
    length(changes) == 1 && return candidate_value(invariant, first(changes))
    if length(changes) == 2
        a, b = first(changes), last(changes)
        duplicates = invariant.duplicates + _duplicate_delta(invariant, a, nothing)
        return Float64(!iszero(duplicates + _duplicate_delta(invariant, b, a)))
    end
    foreach(change -> _apply_change!(invariant, change), changes)
    value = invariant_value(invariant)
    foreach(change -> _revert_change!(invariant, change), Iterators.reverse(changes))
    return value
end

function commit_changes!(
        invariant::AllDifferentInvariant, changes::Union{Tuple, AbstractVector})
    foreach(change -> _apply_change!(invariant, change), changes)
    return invariant_value(invariant)
end

function rollback_changes!(
        invariant::AllDifferentInvariant, changes::Union{Tuple, AbstractVector})
    foreach(change -> _revert_change!(invariant, change), Iterators.reverse(changes))
    return invariant_value(invariant)
end

function rebuild_invariant!(invariant::AllDifferentInvariant, values)
    empty!(invariant.counts)
    invariant.duplicates = 0
    for value in values
        _add_value!(invariant, value)
    end
    return invariant_value(invariant)
end

## SECTION - Test Items
@testitem "All Different" tags=[:usual, :constraints, :all_different] begin
    c = USUAL_CONSTRAINTS[:all_different] |> concept
    e = USUAL_CONSTRAINTS[:all_different] |> penalty_f
    vs = Constraints.concept_vs_penalty

    @test c([1, 2, 3, 4])
    @test !c([1, 2, 3, 1])
    @test c([1, 0, 0, 4]; vals = [0])
    @test !c([1, 0, 0, 1]; vals = [0])

    @test vs(c, e, [1, 2, 3, 4])
    @test vs(c, e, [1, 2, 3, 1])
    @test vs(c, e, [1, 0, 0, 4]; vals = [0])
    @test vs(c, e, [1, 0, 0, 1]; vals = [0])
end

@testitem "Repeated integer All Different checks" tags=[:constraints, :all_different] begin
    function exercise(measure)
        check = Constraints.concept_all_different
        for n in (16, 17, 31, 32, 63, 64, 127, 128, 4096, 33)
            xs = collect(n:-1:1)
            xs[1] = typemin(Int)
            xs[2] = typemax(Int)
            @test check(xs)
            if measure
                @test (@allocated check(xs)) == 0
            end
            xs[end] = xs[2]
            @test !check(xs)
            xs[end] = 1
            @test check(xs)
        end
        return true
    end
    @test exercise(true)
    workers = [Threads.@spawn exercise(false) for _ in 1:4]
    @test all(fetch, workers)
end

@testitem "Incremental All Different" tags=[:constraints, :all_different, :invariant] begin
    import Test: @inferred, @test

    penalty = Constraints.make_penalty(:all_different)
    invariant = initialize_invariant(penalty, [1, 2, 3, 4])
    duplicate = InvariantChange(4, 4, 2)

    @test @inferred(invariant_value(invariant)) == 0.0
    @test @inferred(candidate_value(invariant, duplicate)) == 1.0
    @test invariant_value(invariant) == 0.0
    @test commit_changes!(invariant, duplicate) == 1.0
    @test rollback_changes!(invariant, duplicate) == 0.0

    swap = (InvariantChange(1, 1, 2), InvariantChange(2, 2, 1))
    @test candidate_value(invariant, swap) == 0.0
    @test invariant_value(invariant) == 0.0

    strings = initialize_invariant(penalty, ["a", "b", "a"])
    @test invariant_value(strings) == 1.0
    @test candidate_value(strings, InvariantChange(3, "a", "c")) == 0.0

    weighted_penalty = Constraints.concept_penalty(
        :all_different, Constraints.concept(:all_different); penalty = 4)
    penalized = initialize_invariant(weighted_penalty, [1, 2, 3, 4])
    @test supports_incremental(weighted_penalty)
    @test @inferred(invariant_value(penalized)) == 0.0
    @test @inferred(candidate_value(penalized, duplicate)) == 4.0
    @test commit_changes!(penalized, duplicate) == 4.0
    @test rollback_changes!(penalized, duplicate) == 0.0

    except_zero = initialize_invariant(penalty, [0, 0, 1]; vals = [0])
    @test invariant_value(except_zero) == 0.0
    @test candidate_value(except_zero, InvariantChange(1, 0, 1)) == 1.0
    @test candidate_value(except_zero, (InvariantChange(3, 1, 0),)) == 0.0
    @test candidate_value(except_zero, [InvariantChange(1, 0, 0)]) == 0.0

    # Fresh candidate values must not grow or rehash the committed counts.
    sweep(state) = sum(candidate_value(state, InvariantChange(1, 1, k)) for k in 2:10001)
    state = initialize_invariant(penalty, collect(1:64))
    @test sweep(state) == 63.0
    @test (@allocated sweep(state)) == 0
    function double_sweep(state)
        total = 0.0
        for k in 65:10064
            total += candidate_value(
                state, (InvariantChange(1, 1, k), InvariantChange(2, 2, k)))
        end
        return total
    end
    @test double_sweep(state) == 10000.0
    @test (@allocated double_sweep(state)) == 0
    @test_throws KeyError candidate_value(
        state, (InvariantChange(1, 1, 100),
            InvariantChange(2, -1, 1)))
    @test state.counts == Dict(i => 1 for i in 1:64)
    @test candidate_value(state, ()) == 0.0
    @test candidate_value(
        strings, (InvariantChange(1, "a", "c"),
            InvariantChange(2, "b", "c"))) == 1.0

    # Sequential moves may revisit the same position, remove the last copy
    # of a key, or interact through an ignored value.
    for values in ([0, 0, 1], [1, 1, 2], [1, 2, 3])
        trial = initialize_invariant(penalty, values; vals = [0])
        saved = copy(trial.counts)
        for i in eachindex(values), j in eachindex(values), x in 0:3, y in 0:3
            candidate = copy(values)
            a = InvariantChange(i, candidate[i], x)
            candidate[i] = x
            b = InvariantChange(j, candidate[j], y)
            candidate[j] = y
            expected = Float64(!allunique(filter(!iszero, candidate)))
            @test candidate_value(trial, (a, b)) == expected
            @test candidate_value(trial, view([a, b], 1:2)) == expected
        end
        @test trial.counts == saved
    end

    # A sequence of commits with previously unseen keys does not grow the table.
    function commit_sweep(state)
        total = 0.0
        for k in 2:10001
            change = InvariantChange(1, 1, k)
            total += commit_changes!(state, change)
            total += rollback_changes!(state, change)
        end
        return total
    end
    @test commit_sweep(state) == 63.0
    @test (@allocated commit_sweep(state)) == 0
    @test state.counts == Dict(i => 1 for i in 1:64)

    # All keys initially collide at the last bucket. Delete from the middle
    # and ends of a wrapped probe chain, then compare against a dense oracle.
    keys = first(filter(x -> Constraints._bucket(x, 15) == 16, -1000:1000), 8)
    collision_values = keys[1:4]
    colliding = initialize_invariant(penalty, collision_values)
    for position in (1, 3, 4, 2), new in keys
        old = collision_values[position]
        change = InvariantChange(position, old, new)
        collision_values[position] = new
        @test commit_changes!(colliding, change) == penalty(collision_values)
        @test all(k -> get(colliding.counts, k, 0) == count(==(k), collision_values), keys)
        collision_values[position] = old
        @test rollback_changes!(colliding, change) == penalty(collision_values)
        @test colliding.counts == Dict(k => 1 for k in collision_values)
    end
    @test_throws KeyError commit_changes!(colliding, InvariantChange(1, keys[8], 1))
    @test rebuild_invariant!(colliding, collect(1:128)) == 0.0
    @test colliding.counts == Dict(i => 1 for i in 1:128)
    @test rebuild_invariant!(colliding, [typemin(Int), typemax(Int), 0]) == 0.0
    @test colliding.counts[typemin(Int)] == colliding.counts[typemax(Int)] == 1
    @test_throws KeyError colliding.counts[1]
    @test rebuild_invariant!(colliding, Int[]) == 0.0
    @test isempty(colliding.counts)
    @test commit_changes!(except_zero, InvariantChange(1, 0, 1)) == 1.0
    @test rollback_changes!(except_zero, InvariantChange(1, 0, 1)) == 0.0
    @test except_zero.counts == Dict(1 => 1)

    @test rebuild_invariant!(except_zero, [1, 1, 0]) == 1.0

    for assignment in Iterators.product(ntuple(_ -> 1:3, 4)...)
        values = collect(assignment)
        trial = initialize_invariant(penalty, values)
        @test invariant_value(trial) == penalty(values)
        for position in eachindex(values), replacement in 1:3
            change = InvariantChange(position, values[position], replacement)
            candidate = copy(values)
            candidate[position] = replacement
            @test candidate_value(trial, change) == penalty(candidate)
            @test invariant_value(trial) == penalty(values)
        end
        for first in eachindex(values), second in (first + 1):length(values)
            changes = (
                InvariantChange(first, values[first], values[second]),
                InvariantChange(second, values[second], values[first])
            )
            candidate = copy(values)
            candidate[first], candidate[second] = candidate[second], candidate[first]
            @test candidate_value(trial, changes) == penalty(candidate)
            @test commit_changes!(trial, changes) == penalty(candidate)
            @test rollback_changes!(trial, changes) == penalty(values)
        end
    end
end

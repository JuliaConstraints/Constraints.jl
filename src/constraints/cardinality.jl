# cardinality (or global_cardinality or gcc)

const description_cardinality = """
Global constraint that restricts the number of times specific values in a list `values` can appear in `x`.
"""
const description_cardinality_closed = """
Global constraint that restricts the number of times in a list `values` can appear in `x`. It is closed, meaning that the variables in `x` cannot have values outside the ones in `list`.
"""
const description_cardinality_open = """
Global constraint that restricts the number of times in a list `values` can appear in `x`. It is open, meaning that the variables in `x` can have values outside the ones in `list`.
"""

"""
    xcsp_cardinality(list, values, occurs, closed)

Return `true` if the number of occurrences of the values in `values` in `list` satisfies the given condition, `false` otherwise.

## Arguments
- `list::Vector{Int}`: list of values to check.
- `values::Vector{Int}`: list of values to check.
- `occurs::Vector{Int}`: list of occurrences to check.
- `closed::Bool`: whether the constraint is closed or not.

## Variants
- `:cardinality`: $description_cardinality
```julia
concept(:cardinality, x; bool=false, vals)
concept(:cardinality)(x; bool=false, vals)
```
- `:cardinality_closed`: $description_cardinality_closed
```julia
concept(:cardinality_closed, x; vals)
concept(:cardinality_closed)(x; vals)
```
- `:cardinality_open`: $description_cardinality_open
```julia
concept(:cardinality_open, x; vals)
concept(:cardinality_open)(x; vals)
```

## Examples
```julia
c = concept(:cardinality)

c([2, 5, 10, 10]; vals=[2 0 1; 5 1 3; 10 2 3])
c([8, 5, 10, 10]; vals=[2 0 1; 5 1 3; 10 2 3], bool=false)
c([8, 5, 10, 10]; vals=[2 0 1; 5 1 3; 10 2 3], bool=true)
c([2, 5, 10, 10]; vals=[2 1; 5 1; 10 2])
c([2, 5, 10, 10]; vals=[2 0 1 42; 5 1 3 7; 10 2 3 -4])
c([2, 5, 5, 10]; vals=[2 0 1; 5 1 3; 10 2 3])
c([2, 5, 10, 8]; vals=[2 1; 5 1; 10 2])
c([5, 5, 5, 10]; vals=[2 0 1 42; 5 1 3 7; 10 2 3 -4])

cc = concept(:cardinality_closed)
cc([8, 5, 10, 10]; vals=[2 0 1; 5 1 3; 10 2 3])

co = concept(:cardinality_open)
co([8, 5, 10, 10]; vals=[2 0 1; 5 1 3; 10 2 3])
```
"""
function xcsp_cardinality(; list, values, occurs, closed = false)
    counts = zeros(Int, Indices(distinct(values)))
    for t in list
        if t ∉ values
            closed && (return false)
            continue
        else
            incsert!(counts, t)
        end
    end
    for (id, v) in enumerate(values)
        counts[v] ∈ occurs[id] || (return false)
    end
    return true
end

@inline function _cardinality_concept_copy(x, bool, vals)
    values = vals[:, 1]
    occurs = if size(vals, 2) == 1
        ones(Int, size(vals, 1))
    elseif size(vals, 2) ≥ 3
        map(i -> vals[i, 2]:(vals[i, 2] ≤ vals[i, 3] ? 1 : -1):(vals[i, 3]),
            1:size(vals, 1))
    else
        vals[:, 2]
    end
    return xcsp_cardinality(; list = x, values, occurs, closed = bool)
end

@inline _cardinality_concept_accepts(count, ::Val{1}, vals, index) = count == 1
@inline _cardinality_concept_accepts(count, ::Val{2}, vals, index) = count == vals[index, 2]
@inline _cardinality_concept_accepts(count, ::Val, vals, index) = count in vals[index, 2]:(vals[
    index, 2] <= vals[index, 3] ? 1 : -1):vals[index, 3]

@inline function _cardinality_concept_use_scan(x, vals)
    vals isa AbstractMatrix && size(vals, 2) > 0 || return false
    axes(vals, 2) isa Base.OneTo || return false
    x isa Union{AbstractVector, Tuple} || return false
    eltype(x) <: Integer && eltype(vals) <: Integer || return false
    isprimitivetype(eltype(x)) && isprimitivetype(eltype(vals)) || return false
    rows = size(vals, 1)
    return rows <= 4 || rows * length(x) <= 256
end

@inline function _cardinality_concept_scan(x, vals, closed, shape)
    for value in x
        matched = false
        @inbounds for index in axes(vals, 1)
            if vals[index, 1] == value
                matched = true
                break
            end
        end
        if !matched
            closed && (return false)
        end
    end
    @inbounds for index in axes(vals, 1)
        constrained = vals[index, 1]
        occurrences = 0
        for value in x
            value == constrained && (occurrences += 1)
        end
        _cardinality_concept_accepts(occurrences, shape, vals, index) || return false
    end
    return true
end

@inline function _cardinality_concept_matrix(x, vals, closed)
    return size(vals, 2) == 1 ?
           _cardinality_concept_scan(x, vals, closed, Val(1)) :
           size(vals, 2) == 2 ?
           _cardinality_concept_scan(x, vals, closed, Val(2)) :
           _cardinality_concept_scan(x, vals, closed, Val(3))
end

@usual function concept_cardinality(x; bool = false, vals)
    if _cardinality_concept_use_scan(x, vals)
        return _cardinality_concept_matrix(x, vals, bool)
    end
    return _cardinality_concept_copy(x, bool, vals)
end

@usual concept_cardinality_closed(x; vals) = concept_cardinality(x; bool = true, vals)
@usual concept_cardinality_open(x; vals) = concept_cardinality(x; bool = false, vals)

## SECTION - Test Items
@testitem "Cardinality" tags=[:usual, :constraints, :cardinality] begin
    c = USUAL_CONSTRAINTS[:cardinality] |> concept
    e = USUAL_CONSTRAINTS[:cardinality] |> penalty_f
    vs = Constraints.concept_vs_penalty

    @test c([2, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3])
    @test c([8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3], bool = false)
    @test !c([8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3], bool = true)
    @test c([2, 5, 10, 10]; vals = [2 1; 5 1; 10 2])
    @test c([2, 5, 10, 10]; vals = [2 0 1 42; 5 1 3 7; 10 2 3 -4])
    @test !c([2, 5, 5, 10]; vals = [2 0 1; 5 1 3; 10 2 3])
    @test !c([2, 5, 10, 8]; vals = [2 1; 5 1; 10 2])
    @test !c([5, 5, 5, 10]; vals = [2 0 1 42; 5 1 3 7; 10 2 3 -4])

    @test vs(c, e, [2, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3])
    @test vs(c, e, [8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3], bool = false)
    @test vs(c, e, [8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3], bool = true)
    @test vs(c, e, [2, 5, 10, 10]; vals = [2 1; 5 1; 10 2])
    @test vs(c, e, [2, 5, 10, 10]; vals = [2 0 1 42; 5 1 3 7; 10 2 3 -4])
    @test vs(c, e, [2, 5, 5, 10]; vals = [2 0 1; 5 1 3; 10 2 3])
    @test vs(c, e, [2, 5, 10, 8]; vals = [2 1; 5 1; 10 2])
    @test vs(c, e, [5, 5, 5, 10]; vals = [2 0 1 42; 5 1 3 7; 10 2 3 -4])

    cc = USUAL_CONSTRAINTS[:cardinality_closed] |> concept
    ec = USUAL_CONSTRAINTS[:cardinality_closed] |> penalty_f
    @test cc([8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3]) ==
          c([8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3], bool = true)
    @test vs(cc, ec, [8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3])

    co = USUAL_CONSTRAINTS[:cardinality_open] |> concept
    eo = USUAL_CONSTRAINTS[:cardinality_open] |> penalty_f
    @test co([8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3]) ==
          c([8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3], bool = false)
    @test vs(co, eo, [8, 5, 10, 10]; vals = [2 0 1; 5 1 3; 10 2 3])
end

@testitem "Cardinality matrix kernels" tags=[
    :usual, :constraints, :cardinality, :penalties, :oracle] begin
    import Test: @test, @test_throws

    c = concept(:cardinality)
    unit = make_penalty(:cardinality)
    p = penalty_f(:cardinality, :value)

    function concept_reference(x, vals, closed)
        values = vals[:, 1]
        occurs = if size(vals, 2) == 1
            ones(Int, size(vals, 1))
        elseif size(vals, 2) >= 3
            [vals[index, 2]:(vals[index, 2] <= vals[index, 3] ? 1 : -1):vals[index, 3]
             for index in axes(vals, 1)]
        else
            vals[:, 2]
        end
        return Constraints.xcsp_cardinality(; list = x, values, occurs, closed)
    end

    function penalty_reference(values, vals, closed)
        counts = Dict{eltype(vals), Int}()
        for index in axes(vals, 1)
            counts[vals[index, 1]] = 0
        end
        outside = 0
        for value in values
            if haskey(counts, value)
                counts[value] += 1
            else
                outside += closed
            end
        end
        violation = Float64(outside)
        for index in axes(vals, 1)
            count = counts[vals[index, 1]]
            occurs = if size(vals, 2) == 1
                1
            elseif size(vals, 2) == 2
                vals[index, 2]
            else
                vals[index, 2]:(vals[index, 2] <= vals[index, 3] ? 1 : -1):vals[index, 3]
            end
            if occurs isa Integer
                violation += Float64(abs(count - occurs))
            elseif count in occurs
                continue
            elseif isempty(occurs)
                violation += 1.0
            else
                violation += count < minimum(occurs) ?
                             Float64(minimum(occurs) - count) :
                             Float64(count - maximum(occurs))
            end
        end
        return violation
    end

    tables = (
        reshape([0, 1], 2, 1),
        [0 1; 1 2],
        [0 1 1; 1 2 2],
        [0 2 1; 1 1 3],
        [0 1 1 99; 1 2 2 -4],
        [0 1; 0 2],
        reshape(Int[], 0, 3)
    )
    for vals in tables, closed in (false, true), n in 0:3
        for assignment in Iterators.product(ntuple(_ -> 0:3, n)...)
            x = collect(assignment)
            @test c(x; vals = vals, bool = closed) == concept_reference(x, vals, closed)
            @test p(x; vals = vals, bool = closed) == penalty_reference(x, vals, closed)
        end
    end

    large_vals = hcat(collect(1:64), ones(Int, 64), fill(2, 64))
    large_x = [mod(i, 17) for i in 1:1000]
    boundary = hcat(collect(0:4), ones(Int, 5), fill(2, 5))
    float_vals = [0.0 1 1; NaN 2 2]
    cases = (
        (large_x, large_vals),
        (collect(1:51), boundary),
        (collect(1:52), boundary),
        ([0.0, -0.0, NaN], float_vals),
        (["a", "x"], Any["a" 1; "b" 2]),
        ((0, 1, 2, 1), tables[3])
    )
    for (x, vals) in cases, closed in (false, true)
        @test c(x; vals = vals, bool = closed) == concept_reference(x, vals, closed)
        @test p(x; vals = vals, bool = closed) == penalty_reference(x, vals, closed)
    end
    for f in (c, unit, p)
        @test_throws BoundsError f([1]; vals = zeros(Int, 2, 0), bool = true)
    end

    function allocated_bytes(f, x, vals)
        f(x; vals = vals, bool = true)
        f(x; vals = vals, bool = true)
        return @allocated f(x; vals = vals, bool = true)
    end
    allocation_tables = (tables[1], tables[2], tables[3], tables[5])
    for n in (3, 12, 48), vals in allocation_tables, f in (c, unit, p)
        x = [mod(i, 3) for i in 1:n]
        @test allocated_bytes(f, x, vals) == 0
    end
end

# Solver-independent XCSP3 structural semantics. This file does not add ICN
# operations or learn constraint-specific primitives. Missing graded penalties
# use the explicit Boolean fallback, never a claim of search-quality parity.

core_operator(::Val{:eq}) = ==
core_operator(::Val{:ne}) = !=
core_operator(::Val{:lt}) = <
core_operator(::Val{:le}) = <=
core_operator(::Val{:gt}) = >
core_operator(::Val{:ge}) = >=
core_operator(::Val{:in}) = in
core_operator(::Val{:notin}) = (x, y) -> x ∉ y
core_operator(op::Symbol) = core_operator(Val(op))
core_condition(value, condition) = core_operator(condition[1])(value, condition[2])
core_condition(value, ::Nothing) = true

function core_expression(op::Symbol, args::Tuple)
    op == :neg && return -args[1]
    op == :abs && return abs(args[1])
    op == :sqr && return args[1]^2
    op == :add && return sum(args)
    op == :sub && return args[1] - args[2]
    op == :mul && return prod(args)
    op == :div && return div(args[1], args[2])
    op == :mod && return rem(args[1], args[2])
    op == :pow && return args[1]^args[2]
    op == :min && return minimum(args)
    op == :max && return maximum(args)
    op == :dist && return abs(args[1] - args[2])
    op == :set && return args
    op == :eq && return all(==(args[1]), args)
    op == :not && return !Bool(args[1])
    op == :and && return all(Bool, args)
    op == :or && return any(Bool, args)
    op == :xor && return isodd(count(Bool, args))
    op == :iff && return all(==(Bool(args[1])), Bool.(args))
    op == :imp && return !Bool(args[1]) || Bool(args[2])
    op == :if && return Bool(args[1]) ? args[2] : args[3]
    return core_operator(op)(args...)
end

_core_index_offset(value::Int, start::Int) = widen(value) - widen(start)
_core_index_offset(value, start) = BigInt(value) - BigInt(start)

function _core_index(value, start, length)
    value isa Real && isfinite(value) && isinteger(value) || return 0
    offset = _core_index_offset(value, start)
    return 0 <= offset < length ? Int(offset) + 1 : 0
end

function _core_rank(list, index, predicate, rank)
    1 <= index <= length(list) || return false
    predicate(list[index]) || return false
    rank == :first && return !any(predicate, @view list[1:(index - 1)])
    rank == :last && return !any(predicate, @view list[(index + 1):end])
    return true
end

core_satisfied(::Val{:intension}, a) = Bool(a.expression)
function core_satisfied(::Val{:clause}, a)
    all(value -> value in (0, 1), a.list) &&
        any(value == positive for (value, positive) in zip(a.list, a.positive))
end

_core_logical_truth(a) = [iszero(child.template(child.list)) for child in a.children]
core_satisfied(::Val{:and}, a) = all(_core_logical_truth(a))
core_satisfied(::Val{:or}, a) = any(_core_logical_truth(a))
core_satisfied(::Val{:not}, a) = !only(_core_logical_truth(a))
core_satisfied(::Val{:xor}, a) = isodd(count(_core_logical_truth(a)))
core_satisfied(::Val{:iff}, a) = allequal(_core_logical_truth(a))
function core_satisfied(::Val{:if_then}, a)
    condition, consequent = _core_logical_truth(a)
    return !condition || consequent
end
function core_satisfied(::Val{:if_then_else}, a)
    condition, consequent, alternative = _core_logical_truth(a)
    return condition ? consequent : alternative
end

function core_satisfied(::Val{:all_equal}, a)
    values = filter(!in(get(a, :except, ())), a.list)
    return isempty(values) || all(==(first(values)), values)
end

@testitem "Core allEqual exceptions are not discarded" default_imports=false begin
    using Test
    import Constraints as C
    @test C.core_satisfied(Val(:all_equal), (; list = [0, 1, 1], except = [0]))
    @test !C.core_satisfied(Val(:all_equal), (; list = [0, 1, 2], except = [0]))
    @test C.core_satisfied(Val(:all_equal), (; list = [0, 0, 0], except = [0]))
    @test C.core_satisfied(Val(:all_equal), (; list = Int[], except = [0]))
    @test !C.core_satisfied(Val(:all_equal), (; list = [0, 1, 1]))
    evaluator = C.CoreEvaluator(Val(:all_equal))
    @test iszero(evaluator((; list = [0, 1, 1], except = [0])))
    @test !iszero(evaluator((; list = [0, 1, 2], except = [0])))
end
function core_satisfied(::Val{:extension}, a)
    matched = any(a.tuples) do tuple
        length(tuple) == length(a.list) || throw(DimensionMismatch("table tuple arity"))
        all(eachindex(a.list)) do i
            cell = tuple[i]
            cell === nothing || (cell isa Union{AbstractSet, AbstractUnitRange} ?
             a.list[i] in cell : cell == a.list[i])
        end
    end
    return matched == get(a, :positive, true)
end

"""Immutable transition index shared by evaluations; NFA working sets remain call-local."""
struct CoreLanguage{D, S, F}
    transitions::D
    start::S
    final::F
    deterministic::Bool
end
function CoreLanguage(transitions; start = nothing, final = nothing)
    sources = Set(first(edge) for edge in transitions)
    destinations = Set(last(edge) for edge in transitions)
    if isnothing(start)
        roots = setdiff(sources, destinations)
        length(roots) == 1 ||
            throw(ArgumentError("MDD must have one root or an explicit start"))
        start = only(roots)
    end
    final = isnothing(final) ? setdiff(destinations, sources) : Set(final)
    table = Dict{Tuple{Any, Any}, Vector{Any}}()
    for (source, symbol, destination) in transitions
        following = get!(() -> Any[], table, (source, symbol))
        destination in following || push!(following, destination)
    end
    return CoreLanguage(table, start, final, all(v -> length(v) == 1, values(table)))
end
function _core_accept(language::CoreLanguage, word)
    if language.deterministic
        current = language.start
        for label in word
            following = get(language.transitions, (current, label), nothing)
            isnothing(following) && return false
            current = only(following)
        end
        return current in language.final
    end
    active, following = Set{Any}([language.start]), Set{Any}()
    for label in word
        empty!(following)
        for current in active
            destinations = get(language.transitions, (current, label), nothing)
            isnothing(destinations) || union!(following, destinations)
        end
        isempty(following) && return false
        active, following = following, active
    end
    return any(v -> v in language.final, active)
end
function _core_accept(a)
    a.transitions isa CoreLanguage && return _core_accept(a.transitions, a.list)
    transitions = a.transitions
    sources = Set(first(edge) for edge in transitions)
    destinations = Set(last(edge) for edge in transitions)
    start = get(a, :start, nothing)
    if isnothing(start)
        roots = setdiff(sources, destinations)
        length(roots) == 1 ||
            throw(ArgumentError("MDD must have one root or an explicit start"))
        start = only(roots)
    end
    final = get(a, :final, setdiff(destinations, sources))
    active = Set([start])
    for label in a.list
        following = empty(active)
        for (source, symbol, destination) in transitions
            source in active && symbol == label && push!(following, destination)
        end
        isempty(following) && return false
        active = following
    end
    return any(state -> state in final, active)
end
core_satisfied(::Val{:regular}, a) = _core_accept(a)
core_satisfied(::Val{:mdd}, a) = _core_accept(a)

function core_satisfied(::Val{:sum}, a)
    if !haskey(a, :coefficients)
        total = all(x -> x isa Integer, a.list) ? sum(big, a.list; init = big(0)) :
                sum(a.list)
        return core_condition(total, a.condition)
    end
    length(a.list) == length(a.coefficients) || throw(DimensionMismatch("sum coefficients"))
    return core_condition(_core_weighted_sum(a.list, a.coefficients), a.condition)
end

function _core_weighted_sum(list, coefficients)
    if list isa AbstractVector{Int} && coefficients isa AbstractVector{Int}
        total = Int128(0)
        for (value, coefficient) in zip(list, coefficients)
            try
                product = Base.Checked.checked_mul(Int128(value), Int128(coefficient))
                total = Base.Checked.checked_add(total, product)
            catch error
                error isa OverflowError || rethrow()
                return sum(
                    (big(v) * c for (v, c) in zip(list, coefficients)); init = big(0))
            end
        end
        return total
    end
    if all(x -> x isa Integer, list) && all(x -> x isa Integer, coefficients)
        return sum(
            (big(value) * coefficient for (value, coefficient) in zip(list, coefficients));
            init = big(0))
    end
    return sum(
        (value * coefficient for (value, coefficient) in zip(list, coefficients)); init = 0)
end
function core_satisfied(::Val{:count}, a)
    core_condition(count(v -> v in a.values, a.list), a.condition)
end
function core_satisfied(::Val{:nvalues}, a)
    core_condition(length(Set(v for v in a.list if v ∉ get(a, :except, ()))), a.condition)
end

function core_satisfied(::Val{:all_different}, a)
    if haskey(a, :list)
        except = get(a, :except, ())
        return all(a.list[i] in except || a.list[i] != a.list[j]
        for i in eachindex(a.list) for j in (i + 1):length(a.list))
    end
    if haskey(a, :matrix)
        except = get(a, :except, ())
        function distinct(row)
            length(Set(v for v in row if v ∉ except)) == count(v -> v ∉ except, row)
        end
        return all(distinct, eachrow(a.matrix)) && all(distinct, eachcol(a.matrix))
    end
    lists = a.lists
    except = get(a, :except, ())
    return all(lists[i] in except || lists[i] != lists[j] for i in eachindex(lists)
    for j in (i + 1):length(lists))
end
function core_satisfied(::Val{:ordered}, a)
    x = a.list
    lengths = get(a, :lengths, nothing)
    isnothing(lengths) || length(lengths) in (length(x) - 1, length(x)) ||
        throw(DimensionMismatch("ordered lengths"))
    op = core_operator(get(a, :operator, :le))
    pairs = 1:(length(x) - 1)
    isnothing(lengths) && return all(i -> op(x[i], x[i + 1]), pairs)
    return all(i -> op(_core_ordered_end(x[i], lengths[i]), x[i + 1]), pairs)
end
_core_ordered_end(origin::Int, duration::Int) = widen(origin) + widen(duration)
_core_ordered_end(origin::Integer, duration::Integer) = big(origin) + big(duration)
_core_ordered_end(origin, duration) = origin + duration
function _core_lex(left, right, op)
    length(left) == length(right) || throw(DimensionMismatch("lex list lengths"))
    for i in eachindex(left)
        left[i] == right[i] && continue
        return core_operator(op)(left[i], right[i])
    end
    return op in (:le, :ge)
end
function core_satisfied(::Val{:lex}, a)
    op = get(a, :operator, :le)
    if haskey(a, :matrix)
        rows, columns = collect(eachrow(a.matrix)), collect(eachcol(a.matrix))
        return all(i -> _core_lex(rows[i], rows[i + 1], op), 1:(length(rows) - 1)) &&
               all(i -> _core_lex(columns[i], columns[i + 1], op), 1:(length(columns) - 1))
    end
    return all(i -> _core_lex(a.lists[i], a.lists[i + 1], op), 1:(length(a.lists) - 1))
end
"""Prepare implicit precedence values from model domains, outside candidate evaluation."""
core_precedence_values(domains) = sort!(unique!(collect(Iterators.flatten(domains))))

@testitem "Core precedence implicit values require domain metadata" default_imports=false begin
    using Test
    import Constraints as C
    @test C.core_precedence_values(([0, 2], [1, 2])) == [0, 1, 2]
    @test !C.core_satisfied(
        Val(:precedence), (; list = [2, 2, 2], domains = [0:2, 0:2, 0:2]))
    @test C.core_satisfied(
        Val(:precedence), (; list = [0, 1, 2], domains = [0:2, 0:2, 0:2]))
    @test C.core_satisfied(Val(:precedence), (; list = [2, 2], values = [2]))
    @test !C.core_satisfied(
        Val(:precedence), (; list = [0, 0], values = [0, 1], covered = true))
    @test_throws ArgumentError C.core_satisfied(Val(:precedence), (; list = [2, 2]))
end

function core_satisfied(::Val{:precedence}, a)
    values = if haskey(a, :values)
        a.values
    elseif haskey(a, :domains)
        core_precedence_values(a.domains)
    else
        throw(ArgumentError("implicit precedence requires the original scope domains or explicit values"))
    end
    previous = 0
    for value in values
        index = findfirst(==(value), a.list)
        if isnothing(index)
            get(a, :covered, false) && return false
            previous = typemax(Int)
        else
            index > previous || return false
            previous = index
        end
    end
    return true
end
function _core_extremum(a, operation)
    isempty(a.list) && return false
    value = operation(a.list)
    core_condition(value, get(a, :condition, nothing)) || return false
    haskey(a, :index) || return true
    index = _core_index(a.index, get(a, :start_index, 1), length(a.list))
    return _core_rank(a.list, index, ==(value), get(a, :rank, :any))
end
core_satisfied(::Val{:minimum}, a) = _core_extremum(a, minimum)
core_satisfied(::Val{:maximum}, a) = _core_extremum(a, maximum)

function _core_arg_extremum(a, operation)
    all(value -> value isa Integer && !(value isa Bool), a.list) || return false
    positions = findall(==(operation(a.list)), a.list)
    tie = get(a, :rank, :any)
    index = big(get(a, :start_index, 0)) - 1
    if tie === :first || tie === :last
        position = tie === :first ? first(positions) : last(positions)
        return core_condition(index + position, a.condition)
    end
    return any(position -> core_condition(index + position, a.condition), positions)
end

core_satisfied(::Val{:minimum_arg}, a) = _core_arg_extremum(a, minimum)
core_satisfied(::Val{:maximum_arg}, a) = _core_arg_extremum(a, maximum)

function core_satisfied(::Val{:element}, a)
    condition = get(a, :condition, nothing)
    predicate = isnothing(condition) ? ==(a.value) : x -> core_condition(x, condition)
    if haskey(a, :matrix)
        row = _core_index(a.row_index, get(a, :row_start, 1), size(a.matrix, 1))
        col = _core_index(a.column_index, get(a, :column_start, 1), size(a.matrix, 2))
        return !iszero(row) && !iszero(col) && predicate(a.matrix[row, col])
    end
    haskey(a, :index) || return any(predicate, a.list)
    index = _core_index(a.index, get(a, :start_index, 1), length(a.list))
    return _core_rank(a.list, index, predicate, get(a, :rank, :any))
end
function core_satisfied(::Val{:channel}, a)
    x, start = a.list, get(a, :start_index, 1)
    if haskey(a, :value)
        index = _core_index(a.value, start, length(x))
        return index != 0 && all(i -> x[i] == (i == index), eachindex(x))
    end
    y, second_start = get(a, :second, x), get(a, :second_start, start)
    length(x) <= length(y) ||
        throw(DimensionMismatch("first channel list must not be longer than second"))
    for i in eachindex(x)
        j = _core_index(x[i], second_start, length(y))
        j != 0 && y[j] == _core_ordered_end(start, i - 1) || return false
    end
    if length(x) == length(y)
        for j in eachindex(y)
            i = _core_index(y[j], start, length(x))
            i != 0 && x[i] == _core_ordered_end(second_start, j - 1) || return false
        end
    end
    return true
end
function core_satisfied(::Val{:stretch}, a)
    x = a.list
    length(a.values) == length(a.widths) || throw(DimensionMismatch("stretch widths"))
    i = 1
    while i <= length(x)
        j = i + 1
        while j <= length(x) && x[j] == x[i]
            j += 1
        end
        key = findfirst(==(x[i]), a.values)
        isnothing(key) && return false
        (j - i) in a.widths[key] || return false
        if j <= length(x) && haskey(a, :patterns)
            (x[i], x[j]) in a.patterns || return false
        end
        i = j
    end
    return true
end
function core_satisfied(::Val{:no_overlap}, a)
    x, lengths = a.origins, a.lengths
    dimension = get(a, :dim, x isa AbstractMatrix ? size(x, 1) : 1)
    size(x) == size(lengths) || throw(DimensionMismatch("noOverlap origins/lengths"))
    all(>=(0), lengths) || return false
    zero_ignored = get(a, :zero_ignored, true)
    if all(v -> v isa Integer, x) && all(v -> v isa Integer, lengths) &&
       dimension > 0 && length(x) % dimension == 0
        if dimension == 1
            if x isa AbstractVector{Int} && lengths isa AbstractVector{Int}
                sorted = true
                overlapping = false
                has_previous = false
                previous_origin = 0
                previous_width = 0
                for (origin, width) in zip(x, lengths)
                    zero_ignored && iszero(width) && continue
                    if has_previous
                        sorted &= origin > previous_origin ||
                                  (origin == previous_origin && width >= previous_width)
                        overlapping |= _core_ordered_end(previous_origin, previous_width) >
                                       origin
                    end
                    previous_origin = origin
                    previous_width = width
                    has_previous = true
                end
                sorted && return !overlapping
            end
            tasks = sort!([(origin, width)
                           for (origin, width) in zip(x, lengths)
                           if !zero_ignored || !iszero(width)])
            return all(_core_ordered_end(tasks[i - 1]...) <= tasks[i][1]
            for i in 2:length(tasks))
        end
        origins = reshape(x, dimension, :)
        widths = reshape(lengths, dimension, :)
        active = [task
                  for task in axes(origins, 2)
                  if !zero_ignored || !any(iszero, view(widths, :, task))]
        for (position, i) in enumerate(active), j in view(active, 1:(position - 1))
            any(1:dimension) do axis
                _core_ordered_end(origins[axis, i], widths[axis, i]) <= origins[axis, j] ||
                    _core_ordered_end(origins[axis, j], widths[axis, j]) <=
                    origins[axis, i]
            end || return false
        end
        return true
    end
    return concept_no_overlap(vec(x); pair_vars = vec(lengths), dim = dimension,
        bool = zero_ignored)
end
function _core_cumulative_int128(origins, lengths, heights, condition)
    profile = Dict{Int128, Int128}()
    for (origin, duration, height) in zip(origins, lengths, heights)
        start = max(Int128(0), Int128(origin))
        try
            stop = Base.Checked.checked_add(Int128(origin), Int128(duration))
            start < stop || continue
            delta = Int128(height)
            profile[start] = Base.Checked.checked_add(get(profile, start, Int128(0)), delta)
            profile[stop] = Base.Checked.checked_add(get(profile, stop, Int128(0)), -delta)
        catch error
            error isa OverflowError || rethrow()
            return nothing
        end
    end
    load = Int128(0)
    for time in sort!(collect(keys(profile)))
        try
            load = Base.Checked.checked_add(load, profile[time])
        catch error
            error isa OverflowError || rethrow()
            return nothing
        end
        core_condition(load, condition) || return false
    end
    return true
end
function core_satisfied(::Val{:cumulative}, a)
    (; origins, lengths, heights) = a
    indexed = haskey(a, :machines)
    length(origins) == length(lengths) == length(heights) &&
        (!indexed || length(origins) == length(a.machines)) ||
        throw(DimensionMismatch("cumulative task operands"))
    all(>=(0), lengths) || return false
    if haskey(a, :ends)
        length(a.ends) == length(origins) || throw(DimensionMismatch("cumulative ends"))
        all(i -> big(origins[i]) + lengths[i] == a.ends[i], eachindex(origins)) ||
            return false
    end
    start_index = get(a, :start_index, 0)
    conditions = indexed ? a.conditions : (a.condition,)
    indexed || core_condition(0, a.condition) || return false
    if !indexed && origins isa AbstractVector{Int} && lengths isa AbstractVector{Int} &&
       heights isa AbstractVector{Int} && a.condition isa Tuple &&
       length(a.condition) == 2 && a.condition[1] isa Symbol &&
       a.condition[1] in (:eq, :ne, :lt, :le, :gt, :ge) && a.condition[2] isa Int
        satisfied = _core_cumulative_int128(origins, lengths, heights, a.condition)
        isnothing(satisfied) || return satisfied
    end
    events = [Dict{BigInt, Tuple{BigInt, Int}}() for _ in conditions]
    for (i, (origin, duration, height)) in enumerate(zip(origins, lengths, heights))
        index = indexed ? big(a.machines[i]) - start_index + 1 : 1
        1 <= index <= length(conditions) || return false
        start, stop = max(big(0), origin), big(origin) + duration
        start < stop || continue
        profile = events[Int(index)]
        for (time, delta, count) in ((start, big(height), 1), (stop, -big(height), -1))
            load, active = get(profile, time, (big(0), 0))
            profile[time] = (load + delta, active + count)
        end
    end
    for (profile, condition) in zip(events, conditions)
        load, active = big(0), 0
        for time in sort!(collect(keys(profile)))
            delta, count = profile[time]
            load += delta
            active += count
            (!indexed || active > 0) && !core_condition(load, condition) && return false
        end
    end
    return true
end
function core_satisfied(::Val{:bin_packing}, a)
    x, sizes = a.list, a.sizes
    length(x) == length(sizes) || throw(DimensionMismatch("bin packing sizes"))
    all(>=(0), sizes) || return false
    all(v -> v isa Real && isfinite(v) && isinteger(v), x) || return false
    loads = Dict{BigInt, Number}()
    for (bin, size) in zip(x, sizes)
        key = BigInt(bin)
        loads[key] = get(loads, key, big(0)) + size
    end
    if haskey(a, :condition)
        return all(load -> core_condition(load, a.condition), values(loads))
    end
    targets = haskey(a, :loads) ? a.loads : a.conditions
    start = big(get(a, :start_index, 1))
    all(bin -> start <= bin < start + length(targets), keys(loads)) || return false
    return all(eachindex(targets)) do j
        bin = start + j - 1
        get(a, :occupied_only, false) && !haskey(loads, bin) && return true
        load = get(loads, bin, big(0))
        haskey(a, :loads) ? load == targets[j] : core_condition(load, targets[j])
    end
end
function core_satisfied(::Val{:knapsack}, a)
    length(a.list) == length(a.weights) == length(a.profits) ||
        throw(DimensionMismatch("knapsack data"))
    return core_condition(_core_weighted_sum(a.list, a.weights), a.weight_condition) &&
           core_condition(_core_weighted_sum(a.list, a.profits), a.profit_condition)
end

function _core_flow_in_interval(value, bounds)
    lower, upper = bounds
    return (isnothing(lower) || lower <= value) && (isnothing(upper) || value <= upper)
end

function core_satisfied(::Val{:flow}, a)
    capacities = get(a, :capacities, nothing)
    weights = get(a, :weights, nothing)
    balance = Dict{Integer, BigInt}()
    cost = big(0)
    for (i, (tail, head)) in enumerate(a.arcs)
        amount = BigInt(a.list[i])
        isnothing(capacities) || _core_flow_in_interval(amount, capacities[i]) ||
            return false
        balance[tail] = get(balance, tail, big(0)) + amount
        balance[head] = get(balance, head, big(0)) - amount
        isnothing(weights) || (cost += amount * weights[i])
    end
    all(balance[node] == required
    for (node, required) in zip(sort!(collect(keys(balance))), a.balance)) ||
        return false
    isnothing(weights) && return true
    (; operator, operand) = a.condition
    if operator in (:in, :notin) && operand isa Tuple
        return _core_flow_in_interval(cost, operand) == (operator === :in)
    end
    return core_operator(operator)(cost, operand)
end

function core_satisfied(::Val{:sum_costs}, a)
    get(a, :all_different, false) && !allunique(a.list) && return false
    distinct = get(a, :distinct, false)
    seen = distinct ? Set{BigInt}() : nothing
    cost = big(0)
    for (value, row) in zip(a.list, a.costs)
        if distinct
            value in seen && continue
            push!(seen, value)
        end
        charge = get(row, value, nothing)
        isnothing(charge) && return false
        cost += charge
    end
    return core_condition(cost, a.condition)
end

function core_satisfied(::Val{:balance}, a)
    allowed = get(a, :values, nothing)
    isnothing(allowed) || all(in(allowed), a.list) || return false
    counts = Dict{BigInt, Int}()
    for value in a.list
        key = BigInt(value)
        counts[key] = get(counts, key, 0) + 1
    end
    lower, upper = extrema(values(counts))
    return core_condition(upper - lower, a.condition)
end

function _core_dispersion(a, statistic)
    entries = BigInt.(a.list)
    total = sum(entries)
    declared = get(a, :total, nothing)
    isnothing(declared) || declared == total || return false
    return core_condition(statistic(entries, total, length(entries)), a.condition)
end

function core_satisfied(::Val{:spread}, a)
    _core_dispersion(a, (entries, total, width) -> width * sum(abs2, entries) - abs2(total))
end

function core_satisfied(::Val{:deviation}, a)
    _core_dispersion(
        a, (entries, total, width) -> sum(value -> abs(width * value - total), entries))
end

function core_satisfied(::Val{:permutation}, a)
    left, right = a.first_list, a.second_list
    get(a, :increasing, false) && !issorted(right) && return false
    mapping = get(a, :mapping, nothing)
    isnothing(mapping) && return sort(collect(left)) == sort(collect(right))
    start = get(a, :start_index, 0)
    seen = falses(length(right))
    for (value, index) in zip(left, mapping)
        position = _core_index(index, start, length(right))
        iszero(position) && return false
        (seen[position] || value != right[position]) && return false
        seen[position] = true
    end
    return true
end

function core_satisfied(::Val{:instantiation}, a)
    length(a.list) == length(a.values) &&
        all(i -> a.list[i] == a.values[i], eachindex(a.list))
end
function core_satisfied(::Val{:circuit}, a)
    start = get(a, :start_index, 1)
    normalized = [_core_index(value, start, length(a.list)) for value in a.list]
    size = _subcircuit_size(normalized)
    return !isnothing(size) && (!haskey(a, :size) || size == a.size)
end

# A compiled slide template is a callable zero-set evaluator, supplied by the
# frontend adapter. Window traversal is generic and independent of any solver.
function core_satisfied(::Val{:slide}, a)
    lists = a.lists
    offsets, collects = a.offsets, a.collects
    length(lists) == length(offsets) == length(collects) ||
        throw(DimensionMismatch("slide lists"))
    all(>(0), offsets) && all(>(0), collects) ||
        throw(ArgumentError("positive slide offsets/collects required"))
    circular = get(a, :circular, false)
    # The first list controls termination. Only circular windows wrap.
    isempty(lists) && throw(ArgumentError("slide requires at least one list"))
    any(isempty, lists) && throw(ArgumentError("slide lists must be nonempty"))
    windows = circular ? cld(length(lists[1]), offsets[1]) :
              max(0, fld(length(lists[1]) - collects[1], offsets[1]) + 1)
    if !circular && windows > 0
        all(widemul(windows - 1, offset) + n <= length(list)
        for (list, offset, n) in zip(lists, offsets, collects)) ||
            throw(DimensionMismatch("a secondary list is too short for a linear slide"))
    end
    for step in 0:(windows - 1)
        window = [lists[j][mod1(widemul(step, offsets[j]) + k, length(lists[j]))]
                  for j in eachindex(lists) for k in 1:collects[j]]
        append!(window, get(a, :fixed, ()))
        iszero(a.template(window)) || return false
    end
    return true
end

function core_satisfied(::Val{:seqbin}, a)
    list = a.list
    length(list) >= 2 || throw(ArgumentError("seqbin requires at least two operands"))
    0 <= a.number < length(list) || return false
    window = [list[1], list[2], get(a, :fixed, ())...]
    violations = 0
    for i in 1:(length(list) - 1)
        window[1] = list[i]
        window[2] = list[i + 1]
        iszero(a.hard(window)) || return false
        violations += !iszero(a.soft(window))
        violations <= a.number || return false
    end
    return violations == a.number
end

@testitem "Core slide wraps secondary lists only in circular mode" default_imports=false begin
    import Constraints as C
    using Test

    layout = (; lists = ([1, 2, 1], [1, 2]), offsets = (1, 1), collects = (1, 1),
        template = values -> abs(values[1] - values[2]))
    @test_throws DimensionMismatch C.core_satisfied(Val(:slide), layout)
    @test C.core_satisfied(Val(:slide), (; layout..., circular = true))
    large_offset = (; lists = ([1, 2, 3], [10, 20, 30]), offsets = (1, typemax(Int)),
        collects = (1, 1), circular = true, template = values -> abs(10 * values[1] -
                                                                     values[2]))
    @test C.core_satisfied(Val(:slide), large_offset)
end

"""Selected existing evaluator plus structural checks; Boolean fallback is explicit."""
struct CoreEvaluator{K, F}
    penalty::F
end
function CoreEvaluator(::Val{K}) where {K}
    CoreEvaluator{K, typeof(haskey(USUAL_CONSTRAINTS, K) ? make_penalty(K) : nothing)}(
        haskey(USUAL_CONSTRAINTS, K) ? make_penalty(K) : nothing)
end
function (e::CoreEvaluator{K})(a) where {K}
    # Preserve existing learned/reference evaluators for undecorated numerical forms.
    if K in (:minimum, :maximum) && !haskey(a, :index) && haskey(a, :condition)
        return e.penalty(a.list; op = core_operator(a.condition[1]), val = a.condition[2])
    elseif K == :all_equal && !haskey(a, :except)
        return e.penalty(a.list)
    elseif K == :no_overlap && all(>=(0), a.lengths)
        size(a.origins) == size(a.lengths) ||
            throw(DimensionMismatch("noOverlap origins/lengths"))
        dimension = get(a, :dim, a.origins isa AbstractMatrix ? size(a.origins, 1) : 1)
        return e.penalty(vec(a.origins); pair_vars = vec(a.lengths), dim = dimension,
            bool = get(a, :zero_ignored, true))
    end
    return Float64(!core_satisfied(Val(K), a))
end

@testitem "Core integer kernels preserve exact arithmetic" default_imports=false begin
    using Test
    import Constraints as C
    hi = typemax(Int)
    lo = typemin(Int)
    for x in ([lo, lo, lo], [hi, hi, hi], [lo, hi, 1], Int[])
        @test C._core_weighted_sum(x, x) == sum(abs2, big.(x); init = big(0))
    end
    for (origins, lengths) in (([0, 1], [1, 2]), ([1, 0], [2, 1]),
            ([hi - 1, hi], [2, 1]), ([1, 1], [0, 1]), ([-2, 0], [3, 0])),
        zero_ignored in (false, true)

        exact = (; origins = big.(origins), lengths = big.(lengths), zero_ignored)
        @test C.core_satisfied(Val(:no_overlap), (; origins, lengths, zero_ignored)) ==
              C.core_satisfied(Val(:no_overlap), exact)
        for heights in ([hi, hi], [lo, 1], [3, -2]),
            condition in ((:le, hi), (:ge, 0), (:le, 1))

            @test C.core_satisfied(
                Val(:cumulative), (; origins, lengths, heights, condition)) ==
                  C.core_satisfied(Val(:cumulative),
                (; origins = big.(origins),
                    lengths = big.(lengths), heights = big.(heights), condition))
        end
    end
end

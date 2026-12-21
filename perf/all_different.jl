module AllDifferentCases

using Constraints

function prepare()
    values = collect(1:64)
    penalty = Constraints.make_penalty(:all_different)
    state = initialize_invariant(penalty, values)
    return (; values, penalty, state)
end

# Recompute the same prospective replacement as single() using the public
# stateless API. Restore the input before verification, even on failure.
function standard(ctx)
    total = 0.0
    try
        for k in 2:10001
            ctx.values[1] = k
            total += ctx.penalty(ctx.values)
        end
    finally
        ctx.values[1] = 1
    end
    return total
end

function single(ctx)
    return sum(candidate_value(ctx.state, InvariantChange(1, 1, k)) for k in 2:10001)
end

function multiple(ctx)
    total = 0.0
    for k in 65:10064
        changes = (InvariantChange(1, 1, k), InvariantChange(2, 2, k))
        total += candidate_value(ctx.state, changes)
    end
    return total
end

function commit_revert(ctx)
    total = 0.0
    for k in 2:10001
        change = InvariantChange(1, 1, k)
        total += commit_changes!(ctx.state, change)
        total += rollback_changes!(ctx.state, change)
    end
    return total
end

function make_case(params)
    operation = getproperty(@__MODULE__, Symbol(params["operation"]))
    expected = operation === multiple ? 10000.0 : 63.0
    function verify(ctx, result)
        result == expected && ctx.values == 1:64 &&
            iszero(invariant_value(ctx.state)) &&
            ctx.state.counts == Dict(i => 1 for i in 1:64)
    end
    return (; prepare, operation, verify)
end

end

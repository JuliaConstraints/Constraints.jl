using Test, Constraints

@testset "AllDifferent penalty small-scope scan" begin
    repair = penalty_f(:all_different, :repair)
    pairs = penalty_f(:all_different, :pair_conflicts)

    # Independent reference: the Dict/isequal semantics, written out for comparison.
    function reference(::Val{Mode}, values, vals) where {Mode}
        counts = Dict{eltype(values), Int}()
        violation = 0
        for value in values
            ignored = false
            if vals !== nothing
                for index in axes(vals, 1)
                    if vals[index, 1] == value
                        ignored = true
                        break
                    end
                end
            end
            ignored && continue
            count = get(counts, value, 0)
            violation += Mode === :repair ? !iszero(count) : count
            counts[value] = count + 1
        end
        return Float64(violation)
    end
    reference_repair(values; vals = nothing) = reference(Val(:repair), values, vals)
    reference_pairs(values; vals = nothing) = reference(Val(:pairs), values, vals)

    @testset "exhaustive small scopes match the reference" begin
        for assignment in Iterators.product(ntuple(_ -> 1:3, 4)...)
            values = collect(assignment)
            for vals in (nothing, [1], [2], [1 2; 3 4], [3, 1])
                @test repair(values; vals) == reference_repair(values; vals)
                @test pairs(values; vals) == reference_pairs(values; vals)
            end
        end
        for assignment in Iterators.product(ntuple(_ -> 1:4, 5)...)
            values = collect(assignment)
            for vals in (nothing, [1, 2], [2 4; 1 3])
                @test repair(values; vals) == reference_repair(values; vals)
                @test pairs(values; vals) == reference_pairs(values; vals)
            end
        end
    end

    @testset "exactness against the all_different concept" begin
        alldifferent = concept(:all_different)
        for assignment in Iterators.product(ntuple(_ -> 1:3, 4)...)
            values = collect(assignment)
            for vals in (nothing, [1], [2])
                satisfied = alldifferent(values; vals)
                @test iszero(repair(values; vals)) == satisfied
                @test iszero(pairs(values; vals)) == satisfied
                @test repair(values; vals) >= 0.0
                @test pairs(values; vals) >= 0.0
            end
        end
    end

    @testset "isequal semantics are preserved" begin
        # Dict keys compare with isequal: NaN equals NaN, -0.0 differs from 0.0,
        # while vals exceptions keep their == reading.
        @test repair([0.0, -0.0]) == 0.0
        @test pairs([0.0, -0.0]) == 0.0
        @test repair([NaN, NaN]) == 1.0
        @test pairs([NaN, NaN, NaN]) == 3.0
        @test repair([0.0, 0.0, -0.0]) == 1.0
        @test pairs([0.0, 0.0, -0.0]) == 1.0
        for values in ([0.0, -0.0], [NaN, NaN], [NaN, 1.0, NaN], [0.0, 0.0, -0.0],
                [1.0, -0.0, 0.0, NaN], Float64[], [0.0, NaN, -0.0, NaN])
            for vals in (nothing, [0.0], [NaN], [-0.0])
                @test repair(values; vals) == reference_repair(values; vals)
                @test pairs(values; vals) == reference_pairs(values; vals)
            end
        end
    end

    @testset "scan boundary, large scopes and fallback inputs match the reference" begin
        for n in (0, 1, 2, 31, 32, 33, 64, 100)
            dense = [mod(7i, max(2, n ÷ 2)) + 1 for i in 1:n]
            distinct = collect(1:n)
            for values in (dense, distinct), vals in (nothing, [1], [1, 2])
                @test repair(values; vals) == reference_repair(values; vals)
                @test pairs(values; vals) == reference_pairs(values; vals)
            end
        end
        for values in (["a", "b", "a"], Any[1, 1.0, "a", "a"], (1, 2, 1, 3),
                (i for i in [1, 2, 1]))
            for vals in (nothing, [1], ["a"])
                @test repair(values; vals) == reference_repair(values; vals)
                @test pairs(values; vals) == reference_pairs(values; vals)
            end
        end
    end

    @testset "zero allocations on small scopes" begin
        function allocated_bytes(penalty, values, vals)
            penalty(values; vals)
            return @allocated penalty(values; vals)
        end
        for n in (0, 1, 2, 4, 8, 16, 32)
            dense = [mod(7i, max(2, n ÷ 2)) + 1 for i in 1:n]
            distinct = collect(1:n)
            floats = [mod(3i, max(2, n ÷ 2)) + 0.5 for i in 1:n]
            for values in (dense, distinct, floats)
                for vals in (nothing, [1], [1 2; 3 4])
                    @test allocated_bytes(repair, values, vals) == 0
                    @test allocated_bytes(pairs, values, vals) == 0
                end
            end
        end
        @test allocated_bytes(repair, (1, 2, 1, 3), nothing) == 0
        @test allocated_bytes(pairs, (1, 2, 1, 3), [1]) == 0
    end

    @testset "incremental dispatch is preserved" begin
        @test supports_incremental(repair)
        @test supports_incremental(pairs)
        for assignment in Iterators.product(ntuple(_ -> 1:3, 4)...)
            values = collect(assignment)
            for penalty in (repair, pairs), vals in (nothing, [1])
                invariant = initialize_invariant(penalty, values; vals)
                @test invariant_value(invariant) == penalty(values; vals)
                for position in eachindex(values), replacement in 1:3
                    change = InvariantChange(position, values[position], replacement)
                    candidate = copy(values)
                    candidate[position] = replacement
                    @test candidate_value(invariant, change) == penalty(candidate; vals)
                    @test invariant_value(invariant) == penalty(values; vals)
                end
            end
        end
    end
end

@testset "AllDifferent incremental floating-point vals" begin
    penalties = (penalty_f(:all_different, :repair),
        penalty_f(:all_different, :pair_conflicts))
    reference = concept(:all_different)
    domain = (0.0, -0.0, NaN, 1.0)
    cases = (
        (Float64[0.0, -0.0], nothing),
        (Float64[0.0, 0.0], [-0.0]),
        (Float64[-0.0, -0.0], [0.0]),
        (Float64[NaN, NaN], [NaN]),
        (Float64[NaN, 1.0, NaN], [NaN]),
        (Float64[0.0, 0.0, -0.0], [0.0]),
        (Float64[0.0, 0.0, -0.0], [-0.0]),
        (Float64[0.0, NaN, -0.0, NaN], [0.0 NaN; -0.0 1.0]),
        (Any[0.0, -0.0, NaN], Any[0.0]),
        ([0, 0, 1], [-0.0]),
    )
    # The reference filters vals with ==, while allunique and Dict use isequal.
    for (values, vals) in cases, penalty in penalties
        full = penalty(values; vals)
        invariant = initialize_invariant(penalty, values; vals)
        @test invariant_value(invariant) == full
        @test iszero(full) == reference(values; vals)
        replacements = eltype(values) <: Integer ? (0, 1, 2) : domain
        for position in eachindex(values), replacement in replacements
            change = InvariantChange{Any}(position, values[position], replacement)
            candidate = copy(values)
            candidate[position] = replacement
            expected = penalty(candidate; vals)
            @test candidate_value(invariant, change) == expected
            @test iszero(expected) == reference(candidate; vals)
            @test invariant_value(invariant) == full
        end
    end
    for penalty in penalties, vals in (nothing, [0.0], [-0.0], [NaN])
        values = Float64[0.0, 0.0, -0.0]
        changes = (InvariantChange(1, 0.0, -0.0),
            InvariantChange(2, 0.0, NaN))
        candidate = Float64[-0.0, NaN, -0.0]
        invariant = initialize_invariant(penalty, values; vals)
        @test candidate_value(invariant, changes) == penalty(candidate; vals)
        @test invariant_value(invariant) == penalty(values; vals)
        @test commit_changes!(invariant, changes) == penalty(candidate; vals)
        @test rollback_changes!(invariant, changes) == penalty(values; vals)
    end
end

@testset "NValues distinct counting: zero allocations and preserved semantics" begin
    # Independent reference: the Set/isequal semantics, written out for comparison.
    function reference_count(values, vals)
        distinct = Set{eltype(values)}()
        for value in values
            (isnothing(vals) || value ∉ vals) && push!(distinct, value)
        end
        return length(distinct)
    end

    @testset "exhaustive small scopes match the reference" begin
        for vals in (nothing, Int[], [0], [0, 1, 2]), n in (0, 1, 3)
            for assignment in Iterators.product(ntuple(_ -> 0:2, n)...)
                values = collect(assignment)
                padded = [9; values; 9]
                for input in (values, view(padded, 2:(n + 1)),
                    Iterators.filter(_ -> true, values))
                    @test Constraints._nvalues_count(input, vals) ==
                        reference_count(values, vals)
                end
            end
        end
    end

    @testset "isequal distinctness and == exceptions are preserved" begin
        # Set keys compare with isequal: NaN equals NaN, -0.0 differs from 0.0,
        # while vals exceptions keep their == reading.
        @test Constraints._nvalues_count([0.0, -0.0], nothing) == 2
        @test Constraints._nvalues_count([NaN, NaN], nothing) == 1
        @test Constraints._nvalues_count([0.0, 0.0, -0.0], nothing) == 2
        @test Constraints._nvalues_count([0.0, -0.0], [0.0]) == 0
        @test Constraints._nvalues_count([0.0, -0.0], [-0.0]) == 0
        @test Constraints._nvalues_count([NaN, NaN], [NaN]) == 1
        @test Constraints._nvalues_count([NaN, 1.0, NaN], [1.0]) == 1
        for values in ([0.0, -0.0], [NaN, NaN], [NaN, 1.0, NaN], [0.0, 0.0, -0.0],
                [1.0, -0.0, 0.0, NaN], Float64[], [0.0, NaN, -0.0, NaN],
                Any[1, 1.0, "a", "a"], Any[0, -0.0, NaN], [0, 0, 1])
            for vals in (nothing, [0.0], [NaN], [-0.0], [1], ["a"], [0])
                @test Constraints._nvalues_count(values, vals) ==
                    reference_count(values, vals)
            end
        end
    end

    @testset "large scopes, large domains and fallback inputs match the reference" begin
        @test Constraints._nvalues_count(Iterators.Stateful([1, 2, 1, 3]), nothing) == 3
        @test Constraints._nvalues_count(Iterators.filter(isodd, 1:15), [3]) == 7
        for n in (0, 1, 2, 31, 32, 33, 48, 49, 64, 100)
            dense = [mod(7i, max(2, n ÷ 2)) + 1 for i in 1:n]
            distinct = collect(1:n)
            large = [typemax(Int) - i for i in 1:n]
            for values in (dense, distinct, large), vals in (nothing, [1], [typemax(Int)])
                @test Constraints._nvalues_count(values, vals) ==
                    reference_count(values, vals)
            end
        end
        for values in ((1, 2, 1, 3), (i for i in [1, 2, 1]), [1 2; 1 3],
                ["a", "b", "a"], Any[1, 1.0, "a", "a"], [big(2)^100, big(2)^100, 1],
                [0x01, 0x01, 0x02])
            for vals in (nothing, [1], ["a"])
                @test Constraints._nvalues_count(values, vals) ==
                    reference_count(values, vals)
            end
        end
        for vals in ([1 2; 3 4], (0, 2), (v for v in [0, 2]))
            @test Constraints._nvalues_count([0, 1, 2, 1, 3], vals) ==
                reference_count([0, 1, 2, 1, 3], vals)
        end
    end

    @testset "penalty, concept and direct call agree with the reference count" begin
        nvalues_concept = concept(:nvalues)
        penalty = penalty_f(:nvalues, :value)
        for n in (0, 1, 3), assignment in Iterators.product(ntuple(_ -> 0:2, n)...)
            values = collect(assignment)
            for vals in (nothing, [0], [0, 1, 2]), op in (==, !=, <, <=, >, >=),
                target in 0:3
                kept = reference_count(values, vals)
                @test Constraints._nvalues_count(values, vals) == kept
                @test iszero(penalty(values; vals, op, val = target)) == op(kept, target)
                @test nvalues_concept(values; op, val = target, vals) == op(kept, target)
                @test Constraints.xcsp_nvalues(values, (op, target), vals) ==
                    op(kept, target)
            end
        end
    end

    @testset "zero allocations after warmup" begin
        function allocated_bytes(f, args...)
            f(args...)
            return @allocated f(args...)
        end
        penalty = penalty_f(:nvalues, :value)
        for n in (0, 1, 2, 3, 12, 32, 48)
            dense = [mod(i, 3) for i in 1:n]
            distinct = collect(1:n)
            floats = [mod(3i, max(2, n ÷ 2)) + 0.5 for i in 1:n]
            for values in (dense, distinct, floats), vals in (nothing, [0], [0, 1])
                @test allocated_bytes(Constraints._nvalues_count, values, vals) == 0
                bound = bind_penalty(penalty; vals, op = ==, val = 2)
                @test allocated_bytes(bound, values) == 0
            end
        end
        source = [mod(i, 3) for i in 1:48]
        padded = [9; source; 9]
        for input in (view(padded, 2:49), (1, 2, 1, 3))
            @test allocated_bytes(Constraints._nvalues_count, input, [0]) == 0
        end
    end
end

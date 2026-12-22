using Test, Constraints

@testset "Independent penalty libraries and explicit selection" begin
    library = PenaltyLibrary()
    other = PenaltyLibrary()
    p = penalty_profile(:all_different, :repair)
    register_penalty!(library, p; arity = 3, preferred = true)
    @test select_penalty(other, :all_different; arity = 3) === nothing
    @test select_penalty(library, :all_different; arity = 3).evaluator === p
    @test select_penalty(library, :all_different; arity = 2) === nothing
    @test select_penalty(library, :all_different; arity = 3, signature = (:vals,)) ===
          nothing
    @test_throws ArgumentError select_penalty(
        library, :all_different; arity = 2, name = :repair)
    @test_throws ArgumentError register_penalty!(library, p; arity = 3)
    register_penalty!(library, p; arity = 2, preferred = true)
    @test_throws ArgumentError register_penalty!(
        library, :all_different, :alternate, p; arity = 2, preferred = true)
    @test_throws ArgumentError register_penalty!(other, :sum, :invalid, p)
    mktempdir() do directory
        file = joinpath(directory, "penalties.toml")
        save_penalties(file, library)
        loaded = load_penalties(file)
        @test select_penalty(loaded, :all_different; arity = 3).evaluator === p
        @test select_penalty(loaded, :all_different; arity = 2).arity == 2
        write(file, "format = true\npenalties = []")
        @test_throws ArgumentError load_penalties(file)
        write(file, "format = 2")
        @test_throws ArgumentError load_penalties(file)
        register_penalty!(library, :all_different, :opaque, x -> 0.0)
        @test_throws ArgumentError save_penalties(file, library)
        @test read(file, String) == "format = 2"
    end
    policy = (context, candidates) -> only(candidates).name
    @test select_penalty(
        library, :all_different; arity = 3, policy, require_exact = true).evaluator === p
    @test_throws ArgumentError select_penalty(library, :all_different;
        arity = 3, name = :opaque, require_exact = true)
end

@testset "Reject incompatible parameters and corrupt records" begin
    library = PenaltyLibrary()
    @test_throws ArgumentError register_penalty!(library, :sum, :missing, identity)
    @test_throws ArgumentError register_penalty!(library, :all_different, :unknown,
        identity; signature = (:unrelated,))
    register_penalty!(library, penalty_profile(:sum, :value);
        signature = (:val, :op), preferred = true)
    @test select_penalty(
        library, :sum; arity = 3, signature = (:op, :val)).candidate.name === :value
    mktempdir() do directory
        file = joinpath(directory, "library.toml")
        save_penalties(file, library)
        original = read(file, String)
        @test load_penalties(file).preferred == library.preferred
        for field in ("memory = true", "signature = [1]", "preferred = 1",
            "exactness = \"surrogate\"", "extra = 1")
            key = first(split(field))
            bad = key == "extra" ? original * "\n$field\n" :
                  replace(original, Regex("(?m)^\\s*" * key * " = .*") => field)
            @test bad != original
            write(file, bad)
            @test_throws ArgumentError load_penalties(file)
        end
    end
end

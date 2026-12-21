@testset "Aqua.jl" begin
    import Aqua
    import Constraints

    Aqua.test_all(Constraints)
end

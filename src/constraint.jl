"""
    USUAL_SYMMETRIES
A Dictionary that contains the function to apply for each symmetry to avoid searching a whole space.
"""
const USUAL_SYMMETRIES = Dict(:permutable => sort)

"""
    Constraint
Parametric structure with the following fields.
- `concept`: a Boolean function that, given an assignment `x`, outputs `true` if `x` satisfies the constraint, and `false` otherwise.
- `penalty`: a positive function that works as preferences over invalid assignments. Return `0.0` if the constraint is satisfied, and a strictly positive real otherwise.
"""
mutable struct Constraint{FConcept <: Function, FPenalty <: Function}
    args::Int
    concept::FConcept
    description::String
    penalty::FPenalty
    params::Vector{Dict{Symbol, Bool}}
    symmetries::Set{Symbol}

    function Constraint(;
            args = 0,
            concept = x -> true,
            description = "No given description!",
            penalty = (x; param = 0, dom_size = 0) -> Float64(!concept(x)),
            params = Vector{Dict{Symbol, Bool}}(),
            syms = Set{Symbol}()
    )
        return new{typeof(concept), typeof(penalty)}(
            args,
            concept,
            description,
            penalty,
            params,
            syms
        )
    end
end

"""A Boolean concept mapped to zero when satisfied and a fixed positive penalty otherwise.

The final type parameter is an internal compile-time marker. It preserves the unit-weight
call and incremental specializations while weighted penalties share the same public type.
"""
struct ConceptPenalty{S, F <: Function, P <: Real, W} <: Function
    concept::F
    penalty::P

    function ConceptPenalty{S, F, P, W}(
            concept::F, penalty::P) where {
            S, F <: Function, P <: Real, W}
        value = Float64(penalty)
        isfinite(value) && value > 0 || throw(ArgumentError(
            "a concept penalty must be finite and strictly positive"))
        W in (Val{true}, Val{false}) || throw(ArgumentError(
            "invalid concept penalty specialization"))
        (W === Val{true}) == isone(penalty) || throw(ArgumentError(
            "concept penalty specialization does not match its weight"))
        return new{S, F, P, W}(concept, penalty)
    end
end

function ConceptPenalty{S}(
        concept::F, penalty::P, ::Val{W}) where {
        S, F <: Function, P <: Real, W}
    ConceptPenalty{S, F, P, Val{W}}(concept, penalty)
end

function ConceptPenalty{S}(concept::F) where {S, F <: Function}
    ConceptPenalty{S}(concept, 1.0, Val(true))
end

function ConceptPenalty{S}(concept::F, penalty::P) where {
        S, F <: Function, P <: Real}
    return isone(penalty) ? ConceptPenalty{S}(concept, penalty, Val(true)) :
           ConceptPenalty{S}(concept, penalty, Val(false))
end

function ConceptPenalty(symb::Symbol, concept::F; penalty::Real = 1.0) where {F <: Function}
    ConceptPenalty{symb}(concept, penalty)
end

function ConceptPenalty(
        symb::Symbol, concept::F, penalty::P) where {
        F <: Function, P <: Real}
    ConceptPenalty{symb}(concept, penalty)
end

function (penalty::ConceptPenalty{S, F, P, Val{true}})(
        x; X = nothing, dom_size = nothing, params...) where {S, F, P}
    return Float64(!penalty.concept(x; params...))
end

function (penalty::ConceptPenalty{S, F, P, Val{false}})(
        x; X = nothing, dom_size = nothing, params...) where {S, F, P}
    return penalty.concept(x; params...) ? 0.0 : Float64(penalty.penalty)
end

"""
    concept_penalty([symb], concept; penalty = 1.0)

Build an exact cost from a Boolean concept. The weight is finite, strictly positive and
unit by default. The symbolic identity is carried by the concrete type so registered
constraints may attach incremental invariants without a second public concept type.
"""
function concept_penalty(
        symb::Symbol, concept::F; penalty::Real = 1.0) where {F <: Function}
    return ConceptPenalty(symb, concept, penalty)
end

function concept_penalty(concept::F; penalty::Real = 1.0) where {F <: Function}
    return concept_penalty(:anonymous, concept; penalty)
end

"""
    concept(c::Constraint)
Return the concept (function) of constraint `c`.
    concept(c::Constraint, x...; param = nothing)
Apply the concept of `c` to values `x` and optionally `param`.
"""
concept(c::Constraint) = c.concept
function concept(c::Constraint, x; param = nothing)
    return isnothing(param) ? concept(c)(x) : concept(c)(x; param)
end

"""
    penalty_f(c::Constraint)
Return the penalty function of constraint `c`.
    penalty_f(c::Constraint, x; param = nothing)
Apply the penalty function of `c` to values `x` and optionally `param`.
"""
penalty_f(c::Constraint) = c.penalty
function penalty_f(c::Constraint, x; param = nothing, dom_size = 0)
    return isnothing(param) ? penalty_f(c)(x; dom_size) : penalty_f(c)(x; param, dom_size)
end

"""
    args(c::Constraint)
Return the expected length restriction of the arguments in a constraint `c`. The value `nothing` indicates that any strictly positive number of value is accepted.
"""
args(c::Constraint) = c.args

"""
    params_length(c::Constraint)
Return the expected length restriction of the arguments in a constraint `c`. The value `nothing` indicates that any strictly positive number of parameters is accepted.
"""
params_length(c::Constraint) = c.params_length

"""
    symmetries(c::Constraint)
Return the list of symmetries of `c`.
"""
symmetries(c::Constraint) = c.symmetries

"""
    make_penalty(symb::Symbol, [concept]; prefer_concept = false, fallback_penalty = 1.0)

Create a function that returns a penalty based on the predicate of the constraint identified by the symbol provided.

## Arguments
- `symb::Symbol`: The symbol used to determine the penalty function to be returned. The function first checks if a predicate with the prefix "icn_" exists in the Constraints module. If it does, it returns that function. If it doesn't, it checks for a predicate with the prefix "penalty_". If that exists, it returns that function. If neither exists, it returns a function that evaluates the predicate with the prefix "concept_" and returns the negation of its result cast to Float64.
- `prefer_concept`: Bypass registered learned and handcrafted penalties to execute the Boolean
  concept cost explicitly.
- `fallback_penalty`: Strictly positive finite cost used when the Boolean concept is false.

## Returns
- Function: A function that takes in a variable `x` and an arbitrary number of parameters `params`. The function returns a Float64.

# Examples
```julia
p = make_penalty(:all_different)
p([1, 2, 3]) # Returns 0.0
p([1, 1, 3]) # Returns 1.0
```
"""
function make_penalty(symb::Symbol, concept_f::Union{Nothing, Function} = nothing;
        prefer_concept::Bool = false, fallback_penalty::Real = 1.0)
    icn_symb = Symbol("icn_$symb")
    !prefer_concept && isdefined(Constraints, icn_symb) &&
        return getfield(Constraints, icn_symb)

    penalty_symb = Symbol("penalty_$symb")
    !prefer_concept && isdefined(Constraints, penalty_symb) &&
        return getfield(Constraints, penalty_symb)

    if isnothing(concept_f)
        concept_symb = Symbol("concept_$symb")
        isdefined(Constraints, concept_symb) ||
            throw(ArgumentError("No concept or penalty function is defined for constraint :$symb"))
        concept_f = getfield(Constraints, concept_symb)
    end
    return concept_penalty(symb, concept_f; penalty = fallback_penalty)
end

"""
    shrink_concept(s)

Simply delete the `concept_` part of symbol or string starting with it. TODO: add a check with a warning if `s` starts with something different.
"""
shrink_concept(s) = Symbol(string(s)[9:end])

"""
    concept_vs_penalty(c, p, args...; kargs...)

Compare the results of a concept function and a penalty function for the same inputs. It is mainly used for testing purposes.

# Arguments
- `c`: The concept function.
- `p`: The penalty function.
- `args...`: Positional arguments to be passed to both the concept and penalty functions.
- `kargs...`: Keyword arguments to be passed to both the concept and penalty functions.

# Returns
- Boolean: Returns true if the result of the concept function is not equal to whether the result of the penalty function is greater than 0.0. Otherwise, it returns false.

# Examples
```julia
concept_vs_penalty(all_different, make_penalty(:all_different), [1, 2, 3]) # Returns false
```
"""
function concept_vs_penalty(c, p, args...; kargs...)
    return c(args...; kargs...) ≠ (p(args...; kargs...) > 0.0)
end

@testitem "Empty constraint" tags=[:constraint, :empty] begin
    c = Constraint()
    @test concept(c, []) == true
    @test penalty_f(c, []) == 0.0
    @test penalty_f(c) === c.penalty
end

@testitem "Concept penalties resolve their function once" tags=[:constraint, :penalty] begin
    import Test: @inferred, @test, @test_throws

    penalty = Constraints.make_penalty(:all_different)
    @test penalty isa Constraints.ConceptPenalty{:all_different}
    @test penalty.penalty == 1.0
    @test @inferred(penalty([1, 2, 3])) == 0.0
    @test @inferred(penalty([1, 1, 3])) == 1.0
    @test fieldtype(typeof(penalty), :concept) !== Any
    weighted = Constraints.concept_penalty(
        :all_different, Constraints.concept(:all_different); penalty = 4)
    @test weighted isa Constraints.ConceptPenalty{:all_different}
    @test @inferred(weighted([1, 2, 3])) == 0.0
    @test @inferred(weighted([1, 1, 3])) == 4.0
    @test Constraints.make_penalty(
        :all_different; prefer_concept = true, fallback_penalty = 7)([1, 1]) == 7.0
    @test Constraints.ConceptPenalty(
        :all_different, Constraints.concept(:all_different)).penalty == 1.0
    @test_throws ArgumentError Constraints.concept_penalty(identity; penalty = 0)
    @test_throws ArgumentError Constraints.concept_penalty(identity; penalty = -1)
    @test_throws ArgumentError Constraints.concept_penalty(identity; penalty = Inf)
    @test_throws ArgumentError Constraints.concept_penalty(identity; penalty = NaN)
    @test_throws ArgumentError Constraints.make_penalty(:not_a_constraint)
end

import TOML

const PortablePenalty = Union{CompositionalNetworks.Composition,
    CompositionalNetworks.DecodedPrimitiveICN{:wired_graph}}

export PenaltyLibrary, register_penalty!, select_penalty, save_penalties, load_penalties

const PenaltyScope = Tuple{Symbol, VersionNumber, Symbol, Tuple, Int, Symbol}
const PenaltyKey = Tuple{PenaltyScope, Symbol}

"""An independent collection of penalties. Populate it before preparing models."""
struct PenaltyLibrary
    entries::Dict{PenaltyKey, NamedTuple}
    preferred::Dict{PenaltyScope, Symbol}
end
function PenaltyLibrary()
    PenaltyLibrary(Dict{PenaltyKey, NamedTuple}(), Dict{PenaltyScope, Symbol}())
end

"""
    register_penalty!(library, constraint, name, evaluator; ...)

Add a reference profile, Julia function or compiled composition to a local library.
Learned and user-supplied scores default to surrogate status. Use `exactness=:exact`
only when the zero set is known for the specified signature. An empty signature
matches calls without parameters. The optional arity and domain restrict reuse.
"""
function register_penalty!(library::PenaltyLibrary, constraint::Symbol, name::Symbol,
        evaluator::Union{Function, PortablePenalty, PenaltyProfile};
        version::VersionNumber = constraint_spec(constraint).version,
        variant::Symbol = constraint, signature = (), arity::Union{Nothing, Integer} = nothing,
        domain::Symbol = :any, metric::Symbol = :custom, exactness::Symbol = :surrogate,
        provenance::AbstractString = "user", preferred::Bool = false,
        preparation_cost::Real = 0.0, evaluation_cost::Real = 1.0, memory::Integer = 0)
    spec = constraint_spec(constraint; version)
    if evaluator isa PenaltyProfile
        evaluator.constraint === constraint ||
            throw(ArgumentError("wrong constraint for profile"))
        metric, exactness, provenance = evaluator.metric, evaluator.exactness,
        evaluator.provenance
    end
    exactness in _PENALTY_EXACTNESS || throw(ArgumentError("unknown exactness"))
    isnothing(arity) || (!(arity isa Bool) && 0 <= arity <= typemax(Int)) ||
        throw(ArgumentError("negative arity"))
    all(x -> isfinite(x) && x >= 0, (preparation_cost, evaluation_cost, memory)) ||
        throw(ArgumentError("invalid penalty cost"))
    sig = Tuple(sort!(Symbol[signature...]))
    allunique(sig) && :X ∉ sig || throw(ArgumentError("invalid parameter signature"))
    valid = any(spec.schemas) do schema
        all(k -> haskey(schema, k), sig) &&
            all(k -> schema[k] || k in sig, keys(schema))
    end
    valid || throw(ArgumentError("incompatible signature $sig for $constraint"))
    scope = (constraint, version, variant, sig, isnothing(arity) ? -1 : Int(arity), domain)
    key = (scope, name)
    haskey(library.entries, key) && throw(ArgumentError("duplicate penalty $key"))
    preferred && haskey(library.preferred, scope) &&
        throw(ArgumentError("duplicate preference for $scope"))
    # Guarded callbacks evaluate the original predicate on the complete assignment.
    incremental = evaluator isa PenaltyProfile && exactness === :exact &&
                  evaluator.incremental
    candidate = (; name, kind = :penalty, semantic_id = constraint, version, exactness,
        provenance = String(provenance), incremental, requirements = (:penalty,),
        preparation_cost = Float64(preparation_cost), evaluation_cost = Float64(evaluation_cost),
        memory = Int(memory), auxiliaries = 0)
    library.entries[key] = (; evaluator, candidate, variant, signature = sig,
        arity = isnothing(arity) ? nothing : Int(arity), domain, metric)
    preferred && (library.preferred[scope] = name)
    return library
end

function register_penalty!(lib::PenaltyLibrary, profile::PenaltyProfile; kwargs...)
    return register_penalty!(lib, profile.constraint, profile.name, profile; kwargs...)
end

"""
    select_penalty(lib, id; arity, signature=(), name=nothing, policy=nothing, ...)

Resolve once during preparation. An explicitly requested incompatible profile fails.
A library without a preference or policy leaves the native default unchanged.
"""
function select_penalty(lib::PenaltyLibrary, id::Symbol; arity::Integer, signature = (),
        variant::Symbol = id, version::VersionNumber = constraint_spec(id).version,
        domain::Symbol = :any, name::Union{Nothing, Symbol} = nothing, policy = nothing,
        require_exact::Bool = false, evaluations::Integer = 1)
    sig = Tuple(sort!(Symbol[signature...]))
    arity >= 0 && evaluations >= 0 || throw(ArgumentError("negative arity or evaluations"))
    # Resolve each name against the most specific compatible scope. Prefer a
    # domain-specific binding over an arity-only binding when both apply.
    choices = Dict{Symbol, NamedTuple}()
    preferred = nothing
    preference_rank = -1
    for ((scope, label), entry) in lib.entries
        scope[1] === id && entry.variant === variant &&
            entry.candidate.version == version || continue
        entry.domain in (:any, domain) && entry.signature == sig || continue
        isnothing(entry.arity) || entry.arity == arity || continue
        require_exact && entry.candidate.exactness !== :exact && continue
        rank = 2 * (entry.domain !== :any) + !isnothing(entry.arity)
        if !haskey(choices, label) || choices[label].rank < rank
            choices[label] = (; rank, entry)
        end
        if get(lib.preferred, scope, nothing) === label && rank > preference_rank
            preferred = label
            preference_rank = rank
        end
    end
    decision = nothing
    if isnothing(name)
        if !isnothing(policy) && !isempty(choices)
            matches = sort!([v.entry.candidate for v in values(choices)]; by = x -> x.name)
            context = (;
                semantic_id = id, version, capabilities = (:penalty,), require_exact,
                evaluations = Int(evaluations))
            choice = policy(context, matches)
            if choice isa Symbol
                name = choice
            elseif choice isa NamedTuple && haskey(choice, :name) &&
                   haskey(choice, :trace) && haskey(choice, :component)
                name = choice.name
                decision = choice
            else
                throw(ArgumentError("policy must return a name or representation selection"))
            end
        else
            isnothing(preferred) && return nothing
            name = preferred
        end
    end
    haskey(choices, name) || throw(ArgumentError("incompatible penalty $name for $id"))
    entry = choices[name].entry
    return isnothing(decision) ? entry : merge(entry, (; decision))
end

function _penalty_record(lib, key)
    entry = lib.entries[key]
    p = entry.candidate
    evaluator = entry.evaluator
    data = Dict{String, Any}(
        "constraint" => String(p.semantic_id), "name" => String(p.name),
        "version" => string(p.version), "variant" => String(entry.variant),
        "signature" => String[String(s) for s in entry.signature],
        "domain" => String(entry.domain), "metric" => String(entry.metric),
        "provenance" => p.provenance, "exactness" => String(p.exactness),
        "preferred" => get(lib.preferred, first(key), nothing) === p.name,
        "preparation_cost" => p.preparation_cost, "evaluation_cost" => p.evaluation_cost,
        "memory" => p.memory)
    isnothing(entry.arity) || (data["arity"] = entry.arity)
    if evaluator isa PenaltyProfile
        penalty_profile(p.semantic_id, evaluator.name) === evaluator ||
            throw(ArgumentError("unregistered reference"))
        data["reference"] = String(evaluator.name)
    elseif evaluator isa PortablePenalty
        p.exactness === :surrogate ||
            throw(ArgumentError("portable compositions carry no proof of exactness or bounds"))
        data["composition"] = CompositionalNetworks.composition_record(evaluator)
    else
        throw(ArgumentError("cannot persist an opaque function for $key"))
    end
    return data
end

"""
Save registered references and surrogate compositions without solver state or Julia code.
A composition record contains no proof of exactness or lower bounds. Stronger claims
require in-memory registration by the application after independent verification.
"""
function save_penalties(path::AbstractString, lib::PenaltyLibrary)
    records = [_penalty_record(lib, k) for k in sort!(collect(keys(lib.entries)))]
    data = Dict("format" => 1, "penalties" => records)
    body = sprint(io -> TOML.print(io, data; sorted = true))
    write(path, body)
    return path
end

function _validate_penalty_record(r)
    r isa AbstractDict || throw(ArgumentError("expected a penalty record"))
    string_fields = ("constraint", "name", "version", "variant", "domain", "metric",
        "provenance", "exactness")
    all(k -> get(r, k, nothing) isa String, string_fields) ||
        throw(ArgumentError("invalid penalty metadata"))
    allowed = (string_fields..., "arity", "signature", "preferred",
        "preparation_cost", "evaluation_cost", "memory", "reference", "composition")
    all(k -> k in allowed, keys(r)) || throw(ArgumentError("unknown penalty field"))
    get(r, "preferred", nothing) isa Bool || throw(ArgumentError("invalid preference"))
    memory = get(r, "memory", nothing)
    memory isa Int64 && 0 <= memory <= typemax(Int) ||
        throw(ArgumentError("invalid memory estimate"))
    get(r, "arity", Int64(0)) isa Int64 || throw(ArgumentError("invalid arity"))
    for field in ("preparation_cost", "evaluation_cost")
        get(r, field, nothing) isa Union{Float64, Int64} ||
            throw(ArgumentError("invalid cost estimate"))
    end
    sig = get(r, "signature", nothing)
    sig isa AbstractVector || throw(ArgumentError("invalid signature"))
    for parameter in sig
        parameter isa String || throw(ArgumentError("invalid signature element"))
    end
    xor(haskey(r, "reference"), haskey(r, "composition")) ||
        throw(ArgumentError("expected exactly one evaluator description"))
    if haskey(r, "reference")
        r["reference"] isa String || throw(ArgumentError("invalid reference"))
    else
        r["exactness"] == "surrogate" ||
            throw(ArgumentError("unverified composition cannot certify feasibility or bounds"))
        r["composition"] isa AbstractDict || throw(ArgumentError("invalid composition"))
    end
end

"""Load a new library from versioned data using only registered profiles and ICN primitives."""
function load_penalties(path::AbstractString)
    data = TOML.parsefile(path)
    get(data, "format", nothing) === Int64(1) ||
        throw(ArgumentError("unsupported penalty library"))
    length(data) == 2 && get(data, "penalties", nothing) isa AbstractVector ||
        throw(ArgumentError("invalid penalty library contents"))
    lib = PenaltyLibrary()
    for r in data["penalties"]
        _validate_penalty_record(r)
        id, name = Symbol(r["constraint"]), Symbol(r["name"])
        evaluator = haskey(r, "reference") ? penalty_profile(id, Symbol(r["reference"])) :
                    CompositionalNetworks.restore_composition(r["composition"])
        if evaluator isa PenaltyProfile
            String(evaluator.exactness) == r["exactness"] &&
                String(evaluator.metric) == r["metric"] &&
                evaluator.provenance == r["provenance"] ||
                throw(ArgumentError("reference profile metadata changed"))
        end
        register_penalty!(lib, id, name, evaluator; version = VersionNumber(r["version"]),
            variant = Symbol(r["variant"]), signature = Symbol.(r["signature"]),
            arity = get(r, "arity", nothing), domain = Symbol(r["domain"]), metric = Symbol(r["metric"]),
            exactness = Symbol(r["exactness"]), provenance = r["provenance"], preferred = r["preferred"],
            preparation_cost = r["preparation_cost"], evaluation_cost = r["evaluation_cost"], memory = r["memory"])
    end
    return lib
end

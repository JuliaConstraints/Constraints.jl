using Constraints
using Documenter

makedocs(;
    root = @__DIR__,
    sitename = "Constraints.jl",
    remotes = nothing,
    format = Documenter.HTML(; prettyurls = false, edit_link = nothing, repolink = nothing),
    pages = [
        "Getting started" => "index.md",
        "Evaluating moves" => "moves.md",
        "Performance" => "performance.md",
        "Evaluation API" => "reference.md",
    ],
)

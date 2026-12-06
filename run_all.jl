# Entry point: `julia --project run_all.jl` reproduces everything in results/.

include(joinpath(@__DIR__, "src", "data.jl"))
include(joinpath(@__DIR__, "src", "model.jl"))
include(joinpath(@__DIR__, "src", "ranked_list.jl"))
include(joinpath(@__DIR__, "src", "runs.jl"))
include(joinpath(@__DIR__, "src", "map.jl"))
include(joinpath(@__DIR__, "src", "site.jl"))

data = load_data(joinpath(@__DIR__, "venue_model_data.xlsx"))
run_all(data)

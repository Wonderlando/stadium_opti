# Sanity checks from HANDOFF.md. Run with: julia --project test/runtests.jl

using Test

include(joinpath(@__DIR__, "..", "src", "data.jl"))
include(joinpath(@__DIR__, "..", "src", "model.jl"))

data = load_data(joinpath(@__DIR__, "..", "venue_model_data.xlsx"))  # runs validate()

solve(; kw...) = solve_model!(build_model(data; kw...), data)

@testset "data" begin
    @test length.((data.areas, data.options, data.teams, data.locations)) == (53, 59, 9, 25)
    @test sum(data.E) ≈ 4_299_569 rtol = 1e-6
    @test sum(status_quo_demand(data)) ≈ 3_876_446 rtol = 1e-6
    @test data.options[data.status_quo] == ["J01", "J02", "J05", "J05", "J08", "J08", "J12", "J13", "J16"]
    @test travel_cost(data) ≈ data.t
end

@testset "B = 0" begin
    res = solve(B=0.0)
    @test check_solution(res, data; B=0.0, corrected=true)
    @test all(data.alpha[res.choice] .== 0)
    @test res.attendance <= sum(status_quo_demand(data)) + 1e-6
end

@testset "corrected budget counts a shared option once" begin
    res = solve(B=500.0)
    @test check_solution(res, data; B=500.0, corrected=true)
    @test res.spend ≈ res.budget_charged
end

@testset "draw lets budget raise attendance; no draw is flat" begin
    @test solve(B=500.0).attendance > solve(B=0.0).attendance
    @test solve(B=500.0, draw=false).attendance ≈ solve(B=0.0, draw=false).attendance
end

@testset "one team per new site" begin
    H1 = hosting_one_per_new_site(data)
    @test all(H1[l] == (data.loc_status[l] == "Candidate" ? 1 : data.H[l]) for l in eachindex(data.locations))
    # base model puts three teams in one new arena at B = 700; the rule must prevent that
    shared = solve(B=700.0)
    @test maximum(count(in(data.J_l[l]), shared.choice) for l in eachindex(data.locations) if data.loc_status[l] == "Candidate") > 1
    res = solve(B=700.0, one_team_per_new_site=true)
    @test check_solution(res, data; B=700.0, corrected=true, one_team_per_new_site=true)
    @test solve(B=0.0, one_team_per_new_site=true).objective ≈ solve(B=0.0).objective
end

include(joinpath(@__DIR__, "..", "src", "map.jl"))

@testset "map projection matches OSM tile convention" begin
    @test all(isapprox.(tile_xy(0.0, 0.0, 1), (1.0, 1.0); atol=1e-12))
    @test all(isapprox.(tile_xy(85.0511287798, -180.0, 3), (0.0, 0.0); atol=1e-6))
    v = MAP_VIEWS[1]
    tiles = view_tiles(v)
    @test all(t[1] == v.zoom for t in tiles)
    # every venue and demand area falls inside the metro view's tiles
    xs, ys = extrema(t[2] for t in tiles), extrema(t[3] for t in tiles)
    for (lat, lon) in vcat(data.loc_latlon, data.area_latlon)
        x, y = tile_xy(lat, lon, v.zoom)
        @test xs[1] <= x < xs[2] + 1 && ys[1] <= y < ys[2] + 1
    end
end

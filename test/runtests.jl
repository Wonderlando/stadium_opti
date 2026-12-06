# Sanity checks from HANDOFF.md. Run with: julia --project test/runtests.jl

using Test

include(joinpath(@__DIR__, "..", "src", "data.jl"))
include(joinpath(@__DIR__, "..", "src", "model.jl"))
include(joinpath(@__DIR__, "..", "src", "baselines.jl"))
include(joinpath(@__DIR__, "..", "src", "site.jl"))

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

@testset "robust budget (cost overruns)" begin
    sigma = cost_sd(data)
    j(name) = findfirst(==(name), data.options)
    @test sigma[j("J01")] == 0                                    # status quo: no overrun
    @test sigma[j("J06")] ≈ 0.10 * data.alpha[j("J06")]           # renovation
    @test sigma[j("J19")] ≈ 0.20 * data.alpha[j("J19")]           # new build
    @test sigma[j("J07")] ≈ 0.20 * data.alpha[j("J07")]           # rebuild in place
    # worst case adds the Γ largest overruns, fractional Γ in part
    plan = [j("J06"), j("J09"), j("J01")]
    @test worst_case_spend(data, plan, 0) ≈ data.alpha[j("J06")] + data.alpha[j("J09")]
    @test worst_case_spend(data, plan, 1) ≈ worst_case_spend(data, plan, 0) + sigma[j("J09")]
    @test worst_case_spend(data, plan, 1.5) ≈ worst_case_spend(data, plan, 1) + 0.5 * sigma[j("J06")]
    @test worst_case_spend(data, plan, 9) ≈ worst_case_spend(data, plan, 2)

    nominal = solve(B=500.0)
    @test solve(B=500.0, cost_gamma=0).objective ≈ nominal.objective
    robust = [solve(B=500.0, cost_gamma=Γ) for Γ in (1, 2, 9)]
    for (Γ, res) in zip((1, 2, 9), robust)
        @test check_solution(res, data; B=500.0, corrected=true, cost_gamma=Γ)
        # the dual row bounds the true worst case from above (p, r need not be minimal)
        @test res.budget_charged >= worst_case_spend(data, res.choice, Γ) - 1e-6
    end
    @test issorted([nominal.objective; getfield.(robust, :objective)])
    @test_throws ErrorException build_model(data; B=500.0, corrected=false, cost_gamma=1)
end

@testset "heuristic baselines (greedy, ranked list)" begin
    scorer = PlanScorer(data)
    j(name) = findfirst(==(name), data.options)
    k(name) = findfirst(==(name), data.teams)
    fixed_sq = build_model(data; B=0.0)
    foreach(((kk, jj),) -> fix_choice!(fixed_sq, kk, jj), enumerate(data.status_quo))
    @test score!(scorer, data.status_quo) ≈ solve_model!(fixed_sq, data).objective rtol = 1e-6
    # co-tenants follow: upgrading the Wolves to J06 moves the Lynx too
    moved = apply_change(data, data.status_quo, k("WOL"), j("J06"))
    @test moved[k("LYN")] == j("J06")
    @test !plan_feasible(data, setindex!(copy(data.status_quo), j("J06"), k("WOL")))  # two facilities at Target Center
    for B in (0.0, 300.0, 1000.0)
        g = greedy_plan(data, scorer; B)
        @test plan_cost(data, g.choice) <= B + 1e-6 && plan_feasible(data, g.choice)
        @test score!(scorer, g.choice) >= solve(; B).objective * (1 - 1e-6)   # never beats the MIP
    end

    ranking = rank_changes(data, scorer)
    @test issorted(last.(ranking); rev=true)
    for B in (0.0, 300.0, 1000.0)
        r = ranked_plan(data, ranking; B)
        @test plan_cost(data, r) <= B + 1e-6 && plan_feasible(data, r)
        @test score!(scorer, r) >= solve(; B).objective * (1 - 1e-6)
        @test count(r .!= data.status_quo) <= length(r)   # each team changes at most once by construction
    end

    # extra budget: zero when the plan already matches; found in steps when it needs more money
    target = solve(B=500.0).objective
    greedy_at = B -> greedy_plan(data, scorer; B).choice
    @test extra_budget_to_match(scorer, greedy_at, target; B=500.0) == 0.0
    extra = extra_budget_to_match(scorer, greedy_at, target; B=300.0)   # smallest $10M step that matches
    @test score!(scorer, greedy_at(300.0 + extra)) <= target * (1 + 1e-9)
    @test score!(scorer, greedy_at(300.0 + extra - 10)) > target * (1 + 1e-9)
    @test ismissing(extra_budget_to_match(scorer, greedy_at, 0.0; B=0.0, limit=20.0))
end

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

@testset "results site links only files that exist" begin
    dir = mktempdir()
    write(joinpath(dir, "RESULTS.md"), "# Results\n\n| a | b |\n|---|---|\n| 1 | 2 |\n")
    write(joinpath(dir, "choices.csv"), "x\n")
    export_site(dir)
    hub = read(joinpath(dir, "index.html"), String)
    @test occursin("href=\"choices.csv\"", hub)
    @test !occursin("href=\"robust_summary.csv\"", hub)
    @test occursin("map/index.html", hub)
    @test occursin("<table>", read(joinpath(dir, "results.html"), String))
end

# Scenario runs (HANDOFF.md "Runs") and the files in results/.

using DataFrames, CSV, Plots

const BASE_B = 500.0
const FINE_BUDGETS = 0.0:50.0:1500.0
const ROBUST_BUDGETS = (500.0, 750.0)
const ROBUST_GAMMAS = (0, 1, 2, 3, 9)
const FINE_SWEEP_GAMMA = 1   # robust fine sweeps (shown on the map): protect against the largest single overrun   # Γ = 9 (one project per team) is the box set: every project overruns

# Collects one row per run (scenario_summary.csv) and one row per run × team (choices.csv).
struct RunLog
    summary::DataFrame
    choices::DataFrame
end
RunLog() = RunLog(DataFrame(), DataFrame())

"""
Build, solve, check and log one run. `fixed` maps team index => option index (team-by-team runs).
`f` is the outing-cap factor relative to potential demand; `T0` the travel sigmoid midpoint;
`one_team` caps every candidate (new) site at one team; `cost_gamma` is the robust-budget Γ.
Returns (result, model).
"""
function run_case!(log::RunLog, data, run, group; B, corrected=true, draw=true,
                   f=data.outing_cap_mult, T0=data.sigmoid_T0, one_team=false, cost_gamma=0,
                   fixed=Dict{Int,Int}())
    t = T0 == data.sigmoid_T0 ? data.t : travel_cost(data; T0)
    model = build_model(data; B, corrected, draw, Escale=f / data.outing_cap_mult, t,
                        one_team_per_new_site=one_team, cost_gamma)
    for (k, j) in fixed
        fix_choice!(model, k, j)
    end
    res = solve_model!(model, data)
    check_solution(res, data; B, corrected, one_team_per_new_site=one_team, cost_gamma)
    log_result!(log, data, res; run, group, B, corrected, draw, f, T0, one_team, cost_gamma)
    return res, model
end

function log_result!(log::RunLog, data, res; run, group, B, corrected=true, draw=true,
                     f=data.outing_cap_mult, T0=data.sigmoid_T0, one_team=false, cost_gamma=0)
    push!(log.summary, (; run, group, B, corrected, draw, outing_f=f, T0, one_team_per_new_site=one_team,
        cost_gamma, objective=res.objective, attendance=res.attendance, unmet=res.unmet, spend=res.spend,
        budget_charged=res.budget_charged, worst_case_spend=worst_case_spend(data, res.choice, cost_gamma),
        solve_time_s=res.solve_time, mip_gap=res.gap))
    for (k, j) in enumerate(res.choice)
        push!(log.choices, (; run, team=data.teams[k], option=data.options[j], location=data.opt_place[j],
            upgrade_level=data.opt_level[j], alpha=data.alpha[j], Q=data.Q[j]))
    end
end

# ---- Run 1: budget sweep -------------------------------------------------------

function budget_sweep!(log, data)
    for (name, B) in data.budget_scenarios
        res, _ = run_case!(log, data, "scenario: $name", "scenarios"; B)
        B == 0 && check_zero_budget(res, data)
    end
    for draw in (true, false), B in FINE_BUDGETS
        run_case!(log, data, "fine B=$(Int(B)) draw=$draw", draw ? "fine_sweep" : "fine_sweep_no_draw"; B, draw)
    end
    for B in FINE_BUDGETS
        run_case!(log, data, "fine B=$(Int(B)) one team per new site", "fine_sweep_one_team"; B, one_team=true)
    end
    Γ = FINE_SWEEP_GAMMA
    for one_team in (false, true), B in FINE_BUDGETS
        run_case!(log, data, "fine B=$(Int(B)) Γ=$Γ$(one_team ? " one team per new site" : "")",
                  one_team ? "fine_sweep_one_team_robust" : "fine_sweep_robust"; B, one_team, cost_gamma=Γ)
    end
    for group in ("fine_sweep", "fine_sweep_no_draw", "fine_sweep_one_team", "fine_sweep_robust", "fine_sweep_one_team_robust")
        check_monotone(log.summary[log.summary.group .== group, :], group)
    end
end

# A bigger budget can never raise the optimal objective (hard check). Attendance CAN fall: the
# optimizer may trade fans for lower travel cost, so drops are warned about, not treated as errors.
function check_monotone(sweep, group)
    tol = 1e-6
    all(diff(sweep.objective) .<= tol * maximum(sweep.objective)) ||
        error("Objective increases with B in $group: $(sweep.objective)")
    for n in 2:nrow(sweep)
        if sweep.attendance[n] < sweep.attendance[n-1] * (1 - tol)
            @warn "Attendance falls in $group from B=$(sweep.B[n-1]) to B=$(sweep.B[n])" sweep.attendance[n-1] sweep.attendance[n]
        end
    end
end

function check_zero_budget(res, data)
    all(data.alpha[res.choice] .== 0) || error("B = 0 picked a costly option")
    res.attendance <= sum(status_quo_demand(data)) + 1e-6 ||
        error("B = 0 attendance $(res.attendance) exceeds status-quo demand")
end

# ---- Run 2: joint vs team-by-team ----------------------------------------------

function joint_vs_separate!(log, data; B=BASE_B)
    K = eachindex(data.teams)
    joint, _ = run_case!(log, data, "joint B=$(Int(B))", "joint_vs_separate"; B)

    # Each team alone: the others fixed at status quo, the full budget available to it.
    separate = map(K) do k
        fixed = Dict(k2 => data.status_quo[k2] for k2 in K if k2 != k)
        res, _ = run_case!(log, data, "separate $(data.teams[k]) B=$(Int(B))", "joint_vs_separate"; B, fixed)
        res.choice[k]
    end

    table = DataFrame(team=data.teams,
        joint_option=data.options[joint.choice], joint_location=data.opt_place[joint.choice],
        joint_level=data.opt_level[joint.choice], joint_alpha=data.alpha[joint.choice],
        separate_option=data.options[separate], separate_location=data.opt_place[separate],
        separate_level=data.opt_level[separate], separate_alpha=data.alpha[separate],
        differs=joint.choice .!= separate)

    combined = assess_combination(log, data, separate; B)
    return table, combined
end

# Is the union of the team-by-team choices a feasible plan, and how does it score?
function assess_combination(log, data, choice; B)
    used = unique(choice)
    cost = sum(data.alpha[used])
    location_ok = all(count(in(data.J_l[l]), used) <= 1 for l in eachindex(data.locations))
    hosting_ok = all(count(in(data.J_l[l]), choice) <= data.H[l] for l in eachindex(data.locations))
    combined = (; cost, budget_ok=cost <= B + 1e-6, location_ok, hosting_ok, res=nothing)
    if location_ok && hosting_ok
        # Score the combined plan with the budget relaxed to its own cost, so we can compare it with joint.
        model = build_model(data; B=cost)
        foreach(((k, j),) -> fix_choice!(model, k, j), enumerate(choice))
        res = solve_model!(model, data)
        log_result!(log, data, res; run="separate choices combined (needs B=$(round(cost, digits=1)))",
                    group="joint_vs_separate", B=cost)
        combined = merge(combined, (; res))
    end
    return combined
end

# ---- Run 3: sensitivity at B = 500 ----------------------------------------------

function sensitivity!(log, data; B=BASE_B)
    for f in (0.85, data.outing_cap_mult, 1.0)
        run_case!(log, data, "outing cap f=$f", "sens_outing_cap"; B, f)
    end
    for T0 in (20.0, data.sigmoid_T0, 40.0)
        run_case!(log, data, "travel T0=$(Int(T0))", "sens_travel"; B, T0)
    end
    for corrected in (true, false)
        run_case!(log, data, "corrected=$corrected", "sens_formulation"; B, corrected)
    end
    for draw in (true, false)
        run_case!(log, data, "draw=$draw", "sens_draw"; B, draw)
    end
    for one_team in (false, true)
        run_case!(log, data, "one team per new site=$one_team", "sens_site_rule"; B, one_team)
    end
end

# ---- Run 4: robust budget (cost overruns) ---------------------------------------

# Γ sweep at each budget. (For robust runs budget_charged is the dual bound, which can exceed
# the exact worst_case_spend because nothing pushes p and r down.) One row per (B, Γ): plan, nominal and worst-case cost, and the
# price of robustness (objective increase over Γ = 0, in %).
function robust_sweep!(log, data; budgets=ROBUST_BUDGETS, gammas=ROBUST_GAMMAS)
    rows = DataFrame()
    for B in budgets
        nominal = nothing
        for Γ in gammas
            res, _ = run_case!(log, data, "robust B=$(Int(B)) Γ=$Γ", "robust_budget"; B, cost_gamma=Γ)
            nominal = something(nominal, res)
            funded = sort(unique(data.options[j] for j in res.choice if data.alpha[j] > 0))
            push!(rows, (; B, cost_gamma=Γ, funded_options=join(funded, " "),
                nominal_spend=res.spend, worst_case_spend=worst_case_spend(data, res.choice, Γ),
                nominal_worst_case=worst_case_spend(data, nominal.choice, Γ),
                attendance=res.attendance, objective=res.objective,
                price_of_robustness_pct=100 * (res.objective / nominal.objective - 1)))
        end
        obj = rows.objective[rows.B .== B]   # more protection can never improve the objective
        all(diff(obj) .>= -1e-6 * maximum(obj)) || error("Objective falls as Γ grows at B=$B: $obj")
    end
    return rows
end

# ---- Run 5: heuristic baselines ---------------------------------------------------

const BASELINE_COLUMNS = [:B, :optimal_objective, :optimal_attendance, :optimal_spend, :optimal_funded,
    (Symbol(n, c) for n in (:greedy, :ranked)
     for c in (:_objective, :_gap_pct, :_lost_share_pct, :_extra_budget, :_attendance, :_spend, :_funded))...]

# Greedy and ranked-list plans at every fine-sweep budget (sharing allowed, overruns ignored), logged
# as groups greedy_fine_sweep / ranked_fine_sweep and compared with the optimal fine sweep. Gaps are
# reported three ways: % of the objective, % of the improvement money can buy (vs. the B = 0
# optimum), and the extra budget the heuristic needs to match the optimum. Neither can beat the MIP.
function baseline_sweep!(log, data)
    scorer = PlanScorer(data)
    ranking = rank_changes(data, scorer)
    planners = (greedy = B -> greedy_plan(data, scorer; B).choice,
                ranked = B -> ranked_plan(data, ranking; B))
    optimal = log.summary[log.summary.group .== "fine_sweep", :]
    floor_obj = only(optimal.objective[optimal.B .== 0])
    funded(run) = join(sort(unique(r.option for r in eachrow(log.choices[log.choices.run .== run, :]) if r.alpha > 0)), " ")
    rows = DataFrame()
    for B in FINE_BUDGETS
        opt = only(eachrow(optimal[optimal.B .== B, :]))
        gain = floor_obj - opt.objective
        row = Dict{Symbol,Any}(:B => B, :optimal_objective => opt.objective, :optimal_attendance => opt.attendance,
                               :optimal_spend => opt.spend, :optimal_funded => funded(opt.run))
        for (name, plan_at) in pairs(planners)
            run = "$name B=$(Int(B))"
            res, _ = run_case!(log, data, run, "$(name)_fine_sweep"; B, fixed=Dict(enumerate(plan_at(B))))
            res.objective >= opt.objective * (1 - 1e-6) || error("$name beats the MIP at B=$B")
            gap = max(res.objective - opt.objective, 0.0)   # clip float noise
            row[Symbol(name, :_objective)] = res.objective
            row[Symbol(name, :_gap_pct)] = round(100 * gap / opt.objective; digits=4)
            row[Symbol(name, :_lost_share_pct)] = gain > 1e-6 * floor_obj ? round(100 * gap / gain; digits=2) : 0.0
            row[Symbol(name, :_extra_budget)] = gap > 1e-6 * opt.objective ?
                extra_budget_to_match(scorer, plan_at, opt.objective; B) : 0.0
            row[Symbol(name, :_attendance)] = res.attendance
            row[Symbol(name, :_spend)] = res.spend
            row[Symbol(name, :_funded)] = funded(run)
        end
        push!(rows, (; (k => row[k] for k in BASELINE_COLUMNS)...); promote=true)
    end
    return rows
end

# ---- Outputs ----------------------------------------------------------------------

# Budget, hosting and outing-cap constraints at the base case, with slack and a tight flag.
function binding_table(model, data)
    rows = DataFrame(constraint=String[], id=String[], lhs=Float64[], rhs=Float64[], slack=Float64[], tight=Bool[])
    add(name, id, con) = begin
        lhs, rhs = value(con), normalized_rhs(con)
        push!(rows, (name, id, lhs, rhs, rhs - lhs, rhs - lhs < 1e-6))
    end
    add("budget (3)", "B", model[:budget])
    foreach(l -> add("hosting (6)", data.locations[l], model[:hosting][l]), eachindex(data.locations))
    foreach(i -> add("outing cap (7)", data.areas[i], model[:outing][i]), eachindex(data.areas))
    return rows
end

function plot_attendance(summary, data, path)
    on = summary[summary.group .== "fine_sweep", :]
    off = summary[summary.group .== "fine_sweep_no_draw", :]
    millions(v) = v ./ 1e6
    p = plot(on.B, millions(on.attendance); label="With draw (corrected model)", color="#257de0",
        lw=2, marker=:circle, ms=4, msw=0,
        xlabel="Public budget B (\$M)", ylabel="Season attendance (millions)",
        title="Total attendance vs. public budget", legend=:bottomright,
        grid=:y, gridalpha=0.25, framestyle=:axes, size=(800, 480), dpi=150, left_margin=4Plots.mm,
        bottom_margin=4Plots.mm)
    plot!(p, off.B, millions(off.attendance); label="Without draw (old model)", color="#f47230",
        lw=2, marker=:circle, ms=4, msw=0)
    one = summary[summary.group .== "fine_sweep_one_team", :]
    plot!(p, one.B, millions(one.attendance); label="With draw, one team per new site", color="#00b894",
        lw=2, ls=:dash, marker=:diamond, ms=4, msw=0)
    hline!(p, [millions(sum(data.E))]; label="Outing cap ΣEᵢ", color=:gray, ls=:dash, lw=1)
    savefig(p, path)
end

# Share of the achievable improvement each heuristic loses, by budget.
function plot_baselines(table, path)
    p = plot(table.B, table.ranked_lost_share_pct; label="Ranked list (score once, fund by gain per \$M)",
        color="#f47230", lw=2, marker=:circle, ms=4, msw=0,
        xlabel="Public budget B (\$M)", ylabel="Improvement lost vs. optimal (%)",
        title="Improvement lost by simpler planners", legend=:topleft,
        grid=:y, gridalpha=0.25, framestyle=:axes, size=(800, 440), dpi=150, left_margin=4Plots.mm,
        bottom_margin=4Plots.mm,
        ylims=(0, 1.3 * max(maximum(table.ranked_lost_share_pct), maximum(table.greedy_lost_share_pct), 1.0)))
    plot!(p, table.B, table.greedy_lost_share_pct; label="Greedy (re-score, biggest improvement first)",
        color="#257de0", lw=2, marker=:diamond, ms=4, msw=0)
    savefig(p, path)
end

function run_all(data; outdir=joinpath(@__DIR__, "..", "results"))
    mkpath(outdir)
    log = RunLog()

    println("Run 1: budget sweep"); budget_sweep!(log, data)
    println("Run 2: joint vs. team-by-team"); jvs, combined = joint_vs_separate!(log, data)
    println("Run 3: sensitivity"); sensitivity!(log, data)
    println("Run 4: robust budget"); robust = robust_sweep!(log, data)
    println("Run 5: heuristic baselines"); baselines = baseline_sweep!(log, data)

    _, base = run_case!(log, data, "base B=$(Int(BASE_B)) (for binding.csv)", "binding"; B=BASE_B)

    CSV.write(joinpath(outdir, "scenario_summary.csv"), log.summary)
    CSV.write(joinpath(outdir, "choices.csv"), log.choices)
    CSV.write(joinpath(outdir, "binding.csv"), binding_table(base, data))
    CSV.write(joinpath(outdir, "joint_vs_separate.csv"), jvs)
    CSV.write(joinpath(outdir, "robust_summary.csv"), robust)
    CSV.write(joinpath(outdir, "baselines_vs_optimal.csv"), baselines)
    plot_attendance(log.summary, data, joinpath(outdir, "attendance_vs_budget.png"))
    plot_baselines(baselines, joinpath(outdir, "baselines_vs_optimal.png"))
    export_map(data, log.summary, log.choices; outdir)
    export_site(outdir)

    println("Combined team-by-team plan: cost \$$(round(combined.cost, digits=1))M, ",
            "budget_ok=$(combined.budget_ok), location_ok=$(combined.location_ok), hosting_ok=$(combined.hosting_ok)")
    println("Wrote $(nrow(log.summary)) runs to $outdir")
    return log, jvs, combined
end

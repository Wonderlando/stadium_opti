# The venue-choice MIP. Constraint numbers match HANDOFF.md.

using JuMP, HiGHS

const MIP_REL_GAP = 1e-6   # tight so budget comparisons are not muddied by solver tolerance
const TIME_LIMIT_S = 600.0

"""
    build_model(data; B, corrected=true, draw=true, Escale=1.0, t=data.t, m=data.m, d=data.d)

corrected=false uses the report's original formulation (budget Σ αⱼ xₖⱼ per team, no yⱼ, no (8)–(9)).
draw=false drops (10) and uses status-quo demand dᵢₖ / Q̄ₖ (the model before the draw multiplier).
Escale multiplies the outing cap Eᵢ.
one_team_per_new_site=true caps Hₗ at 1 for candidate (new) sites; existing venues keep their Hₗ.
cost_gamma=Γ makes (3) robust to cost overruns (Bertsimas–Sim budget set): any Γ funded options
may cost up to σⱼ = cost_sd(data)ⱼ more. Γ = 0 is the nominal model. Requires corrected=true.
"""
function build_model(data::VenueData; B=data.B, corrected=true, draw=true, Escale=1.0,
                     t=data.t, m=data.m, d=data.d, one_team_per_new_site=false, cost_gamma=0)
    I, J, K, L = eachindex(data.areas), eachindex(data.options), eachindex(data.teams), eachindex(data.locations)
    e, C, alpha = data.e, data.C, data.alpha
    demand = draw ? d : d ./ data.Qbar'
    H = one_team_per_new_site ? hosting_one_per_new_site(data) : data.H

    model = Model(HiGHS.Optimizer)
    set_silent(model)
    set_attribute(model, "mip_rel_gap", MIP_REL_GAP)
    set_time_limit_sec(model, TIME_LIMIT_S)

    # x and z exist only where e_kj = 1, which enforces (5) eligibility structurally.
    @variable(model, x[k in K, j in J; e[k, j]], Bin)
    @variable(model, z[i in I, k in K, j in J; e[k, j]] >= 0)
    @variable(model, u[i in I, k in K] >= 0)

    @objective(model, Min,
        sum(data.q[i, k] * u[i, k] for i in I, k in K) +
        sum(t[i, j] * z[i, k, j] for i in I, k in K, j in J if e[k, j]))

    # (1) Capacity / flow only if chosen
    @constraint(model, capacity[k in K, j in J; e[k, j]], sum(z[i, k, j] for i in I) <= C[k, j] * x[k, j])
    # (2) Demand balance
    @constraint(model, balance[i in I, k in K], sum(z[i, k, j] for j in J if e[k, j]) + u[i, k] == demand[i, k])
    # (4) One option per team
    @constraint(model, one_option[k in K], sum(x[k, j] for j in J if e[k, j]) == 1)
    # (5) Eligibility: enforced by only creating x[k, j] where e[k, j] = 1
    # (6) Hosting limit
    @constraint(model, hosting[l in L], sum(x[k, j] for j in data.J_l[l], k in K if e[k, j]) <= H[l])
    # (7) Outing cap
    @constraint(model, outing[i in I], sum(z[i, k, j] for k in K, j in J if e[k, j]) <= Escale * data.E[i])

    if corrected
        @variable(model, y[j in J], Bin)
        # (3) Budget on built options: each option is paid for once, however many teams share it.
        # Robust form: max over {δ : 0 ≤ δⱼ ≤ σⱼ, Σ δⱼ/σⱼ ≤ Γ} of Σ (αⱼ + δⱼ) yⱼ ≤ B, replaced by its
        # LP dual: Σ αⱼ yⱼ + Γ p + Σ rⱼ ≤ B with p + rⱼ ≥ σⱼ yⱼ, p, r ≥ 0.
        if cost_gamma > 0
            sigma = cost_sd(data)
            U = [j for j in J if sigma[j] > 0]
            @variable(model, p_rob >= 0)
            @variable(model, r_rob[j in U] >= 0)
            @constraint(model, [j in U], p_rob + r_rob[j] >= sigma[j] * y[j])
            @constraint(model, budget,
                sum(alpha[j] * y[j] for j in J) + cost_gamma * p_rob + sum(r_rob[j] for j in U) <= B)
        else
            @constraint(model, budget, sum(alpha[j] * y[j] for j in J) <= B)
        end
        # (8) Link x and y
        @constraint(model, [k in K, j in J; e[k, j]], x[k, j] <= y[j])
        @constraint(model, [j in J], y[j] <= sum(x[k, j] for k in K if e[k, j]))
        # (9) One facility per location
        @constraint(model, one_facility[l in L], sum(y[j] for j in data.J_l[l]) <= 1)
    else
        cost_gamma == 0 || error("cost_gamma needs corrected=true")
        # (3, original) Budget charged per team: double-counts options shared by two teams
        @constraint(model, budget, sum(alpha[j] * x[k, j] for k in K, j in J if e[k, j]) <= B)
    end

    if draw
        # (10) Draw limit: option j attracts at most m_kj of potential demand
        @constraint(model, draw_limit[i in I, k in K, j in J; e[k, j]], z[i, k, j] <= m[k, j] * demand[i, k] * x[k, j])
    end
    return model
end

# Hosting limits with candidate sites capped at one team (existing venues unchanged).
hosting_one_per_new_site(data::VenueData) =
    [data.loc_status[l] == "Candidate" ? min(data.H[l], 1) : data.H[l] for l in eachindex(data.locations)]

# Cost-overrun size σⱼ for the robust budget: 20% of αⱼ for new construction
# (levels "New build", "New campus arena", "Rebuild in place"), 10% for renovations, 0 if αⱼ = 0.
const OVERRUN_NEW = 0.20
const OVERRUN_RENOVATION = 0.10
is_new_build(level) = startswith(level, "New") || startswith(level, "Rebuild")
cost_sd(data::VenueData) =
    [(is_new_build(data.opt_level[j]) ? OVERRUN_NEW : OVERRUN_RENOVATION) * data.alpha[j]
     for j in eachindex(data.options)]

# Worst-case public cost of a plan when any Γ of its funded options overrun by σⱼ
# (fractional Γ: the next-largest overrun counts in part).
function worst_case_spend(data::VenueData, choice, cost_gamma)
    used = unique(choice)
    over = sort(cost_sd(data)[used]; rev=true)
    g, n = floor(Int, cost_gamma), length(over)
    partial = g < n ? (cost_gamma - g) * over[g+1] : 0.0
    return sum(data.alpha[used]) + sum(over[1:min(g, n)]; init=0.0) + partial
end

# Fix team k to option j (used for the team-by-team runs).
fix_choice!(model, k, j) = fix(model[:x][k, j], 1; force=true)

"""
Solve and summarize. Errors unless HiGHS proves optimality (within MIP_REL_GAP).
`spend` is the real public cost (each used option once); `budget_charged` is what the
budget constraint counted, which differs only in the original formulation.
"""
function solve_model!(model, data::VenueData)
    optimize!(model)
    status = termination_status(model)
    status == OPTIMAL || error("Solve ended with status $status")
    x = model[:x]
    choice = [only(j for j in eachindex(data.options) if data.e[k, j] && value(x[k, j]) > 0.5)
              for k in eachindex(data.teams)]
    budget = model[:budget]
    return (choice = choice,
            objective = objective_value(model),
            attendance = sum(value.(model[:z])),
            unmet = sum(value.(model[:u])),
            spend = sum(data.alpha[unique(choice)]),
            budget_charged = value(budget),
            solve_time = solve_time(model),
            gap = relative_gap(model))
end

# Per-solution sanity checks from HANDOFF.md (fail loudly).
function check_solution(res, data::VenueData; B, corrected, one_team_per_new_site=false, cost_gamma=0)
    if one_team_per_new_site
        for l in eachindex(data.locations)
            data.loc_status[l] == "Candidate" && count(in(data.J_l[l]), res.choice) > 1 &&
                error("More than one team at new site $(data.locations[l])")
        end
    end
    tol = 1e-6
    data.options[res.choice[findfirst(==("VIK"), data.teams)]] == "J01" || error("Vikings left J01")
    res.budget_charged <= B + tol || error("Budget violated: charged $(res.budget_charged) > B = $B")
    if corrected
        res.spend <= B + tol || error("Spend $(res.spend) > B = $B")
        worst = worst_case_spend(data, res.choice, cost_gamma)
        worst <= B + tol || error("Worst-case spend $worst > B = $B at Γ = $cost_gamma")
        used = unique(res.choice)
        for l in eachindex(data.locations)
            count(in(data.J_l[l]), used) <= 1 || error("More than one facility at $(data.locations[l])")
        end
    end
    return true
end

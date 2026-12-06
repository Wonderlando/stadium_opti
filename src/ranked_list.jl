# Ranked-list baseline for the MIP, mimicking a project-ranking process: score every "change" once
# against the status quo, rank by gain per $M, and fund down the list while it fits (no re-scoring).
# A change moves team k to option j; teams already at j's location move with it (co-tenants upgrade
# together). Plans are scored with venue choices fixed and fan flows re-optimized (an LP), so any
# gap to the MIP comes from the ranking, not from a cruder objective.

# Scores plans (team => option vectors) on one reusable model, caching every plan it sees.
struct PlanScorer
    model::Model
    pairs::Vector{Tuple{Int,Int}}
    cache::Dict{Vector{Int},Float64}
end

function PlanScorer(data::VenueData)
    model = build_model(data; B=sum(data.alpha))   # budget is enforced by the ranked list, not here
    pairs = [(k, j) for k in eachindex(data.teams), j in eachindex(data.options) if data.e[k, j]]
    return PlanScorer(model, pairs, Dict{Vector{Int},Float64}())
end

function fix_plan!(s::PlanScorer, choice)
    for (k, j) in s.pairs
        fix(s.model[:x][k, j], choice[k] == j ? 1.0 : 0.0; force=true)
    end
end

function score!(s::PlanScorer, choice)
    get!(s.cache, choice) do
        fix_plan!(s, choice)
        optimize!(s.model)
        termination_status(s.model) == OPTIMAL || error("Plan-scoring LP not optimal for $choice")
        objective_value(s.model)
    end
end

# Hosting limits and one facility per location (the budget is checked separately).
function plan_feasible(data::VenueData, choice)
    used = unique(choice)
    return all(count(in(data.J_l[l]), used) <= 1 && count(in(data.J_l[l]), choice) <= data.H[l]
               for l in eachindex(data.locations))
end

plan_cost(data::VenueData, choice) = sum(data.alpha[unique(choice)])

# Team k moves to option j, and co-tenants at j's location follow; `nothing` if one of them can't.
function apply_change(data::VenueData, choice, k, j)
    new = copy(choice)
    new[k] = j
    for k2 in eachindex(choice)
        (k2 == k || choice[k2] == j || data.opt_loc[choice[k2]] != data.opt_loc[j]) && continue
        data.e[k2, j] || return nothing
        new[k2] = j
    end
    return new
end

# Every improving change from the status quo, best gain per $M first (free changes first).
function rank_changes(data::VenueData, scorer::PlanScorer)
    sq = data.status_quo
    base = score!(scorer, sq)
    ranked = Tuple{Int,Int,Float64}[]
    for (k, j) in scorer.pairs
        sq[k] == j && continue
        new = apply_change(data, sq, k, j)
        (new === nothing || !plan_feasible(data, new)) && continue
        gain = base - score!(scorer, new)
        gain > 1e-6 * abs(base) || continue
        cost = plan_cost(data, new) - plan_cost(data, sq)
        push!(ranked, (k, j, cost <= 0 ? Inf : gain / cost))
    end
    return sort!(ranked; by=last, rev=true)
end

"""
Ranked-list plan at budget B: walk down `ranking` (from rank_changes) and apply each change that
still fits the budget and the site rules. Each team changes at most once.
"""
function ranked_plan(data::VenueData, ranking; B)
    choice = copy(data.status_quo)
    moved = falses(length(choice))
    for (k, j, _) in ranking
        moved[k] && continue
        new = apply_change(data, choice, k, j)
        (new === nothing || plan_cost(data, new) > B + 1e-6 || !plan_feasible(data, new)) && continue
        moved .|= new .!= choice
        choice = new
    end
    return choice
end

"""
Smallest extra budget (in `step` increments, up to `limit`) at which `plan_at(B′)` scores no worse
than `target`; `missing` if none does. Measures the ranked list's gap in public dollars.
"""
function extra_budget_to_match(scorer::PlanScorer, plan_at, target; B, step=10.0, limit=500.0)
    for extra in 0.0:step:limit
        score!(scorer, plan_at(B + extra)) <= target * (1 + 1e-9) && return extra
    end
    return missing
end

# Load venue_model_data.xlsx into a VenueData struct and validate it.
# Reads cached cell values only; never writes to the workbook.

using XLSX

const N_AREAS, N_OPTIONS, N_TEAMS, N_LOCATIONS = 53, 59, 9, 25

struct VenueData
    # Index sets (IDs in workbook order)
    areas::Vector{String}      # i
    options::Vector{String}    # j
    teams::Vector{String}      # k
    locations::Vector{String}  # l
    # Matrices
    d::Matrix{Float64}         # i × k potential season demand
    q::Matrix{Float64}         # i × k unmet-fan penalty
    t::Matrix{Float64}         # i × j travel cost (0–1)
    C::Matrix{Float64}         # k × j season capacity
    e::BitMatrix               # k × j eligibility
    m::Matrix{Float64}         # k × j draw multiplier
    time_il::Matrix{Float64}   # i × l door-to-seat minutes (for travel sensitivity)
    # Vectors
    alpha::Vector{Float64}     # j public cost ($M)
    Q::Vector{Float64}         # j quality multiplier
    opt_loc::Vector{Int}       # j -> index of its location l
    opt_place::Vector{String}  # j location name
    opt_level::Vector{String}  # j upgrade level
    Qbar::Vector{Float64}      # k best attainable quality
    status_quo::Vector{Int}    # k -> index of the team's current (status-quo) option
    E::Vector{Float64}         # i outing cap
    H::Vector{Int}             # l hosting limit
    J_l::Vector{Vector{Int}}   # l -> option indices at that location
    # Scalars from Parameters
    B::Float64
    outing_cap_mult::Float64
    sigmoid_T0::Float64
    sigmoid_scale::Float64
    budget_scenarios::Vector{Pair{String,Float64}}
    # Display info (used by the map only)
    team_name::Vector{String}
    opt_type::Vector{String}
    area_name::Vector{String}
    area_group::Vector{String}
    area_pop::Vector{Float64}
    area_latlon::Vector{Tuple{Float64,Float64}}
    loc_name::Vector{String}
    loc_status::Vector{String}
    loc_latlon::Vector{Tuple{Float64,Float64}}
end

# ---- Low-level readers -------------------------------------------------------

# Whole sheet as a grid where grid[r, c] is Excel row r, column c.
function sheet_grid(xf, tab)
    ws = xf[tab]
    stop = XLSX.get_dimension(ws).stop
    return ws[XLSX.CellRange(XLSX.CellRef(1, 1), stop)]
end

# Matrix tab: IDs across row 3 (from col B), IDs down col A (from row 4) until the first blank.
function read_matrix(xf, tab)
    g = sheet_grid(xf, tab)
    col_ids = String[]
    c = 2
    while c <= size(g, 2) && !ismissing(g[3, c])
        push!(col_ids, string(g[3, c])); c += 1
    end
    row_ids = String[]
    r = 4
    while r <= size(g, 1) && !ismissing(g[r, 1])
        push!(row_ids, string(g[r, 1])); r += 1
    end
    M = Float64.(g[4:3+length(row_ids), 2:1+length(col_ids)])
    return row_ids, col_ids, M
end

# Rows of a list tab from row 4 until the first blank in col A.
function list_rows(g)
    last = 4
    while last <= size(g, 1) && !ismissing(g[last, 1])
        last += 1
    end
    return 4:last-1
end

# Value in col B of the Parameters row whose col A equals `name`.
function parameter(g, name)
    r = findfirst(==(name), coalesce.(g[:, 1], ""))
    r === nothing && error("Parameter '$name' not found in Parameters col A")
    return Float64(g[r, 2])
end

function budget_scenarios(g)
    header = findfirst(==("Budget scenarios to sweep (\$M)"), coalesce.(g[:, 1], ""))
    header === nothing && error("Budget scenario table not found in Parameters")
    out = Pair{String,Float64}[]
    r = header + 2  # skip the column-header row
    while r <= size(g, 1) && !ismissing(g[r, 1])
        push!(out, string(g[r, 1]) => Float64(g[r, 2])); r += 1
    end
    return out
end

# ---- Loader ------------------------------------------------------------------

function load_data(path)
    xf = XLSX.readxlsx(path)

    areas, teams, d = read_matrix(xf, "d_ik")

    # Options_j: j, l, location, type, level, ..., alpha (L = col 12), Q (M = col 13)
    og = sheet_grid(xf, "Options_j")
    orows = list_rows(og)
    options = string.(og[orows, 1])
    opt_loc_id = string.(og[orows, 2])
    opt_place = string.(og[orows, 3])
    opt_level = string.(og[orows, 5])
    alpha = Float64.(og[orows, 12])
    Q = Float64.(og[orows, 13])

    # H_l_and_J_l: l, name, H_l, comma-separated J_l
    hg = sheet_grid(xf, "H_l_and_J_l")
    hrows = list_rows(hg)
    locations = string.(hg[hrows, 1])
    H = Int.(hg[hrows, 3])
    opt_index = Dict(o => n for (n, o) in enumerate(options))
    J_l = [[opt_index[strip(s)] for s in split(string(hg[r, 4]), ",")] for r in hrows]
    loc_index = Dict(l => n for (n, l) in enumerate(locations))
    opt_loc = [loc_index[l] for l in opt_loc_id]

    # Teams_k: current venue (col D), Qbar (col M)
    tg = sheet_grid(xf, "Teams_k")
    trows = list_rows(tg)
    team_ids = string.(tg[trows, 1])
    current_venue = string.(tg[trows, 4])
    Qbar = Float64.(tg[trows, 13])

    # E_i: outing cap in col E
    eg = sheet_grid(xf, "E_i")
    erows = list_rows(eg)
    E_ids = string.(eg[erows, 1])
    E = Float64.(eg[erows, 5])

    # Cities_i: name (B), group (C), population (D), lat (F), lon (G)
    cg = sheet_grid(xf, "Cities_i")
    crows = list_rows(cg)
    city_ids = string.(cg[crows, 1])
    # Locations_l: name (B), status (C), lat (E), lon (F)
    lg = sheet_grid(xf, "Locations_l")
    lrows = list_rows(lg)
    loc_ids = string.(lg[lrows, 1])

    pg = sheet_grid(xf, "Parameters")

    mats = Dict(tab => read_matrix(xf, tab) for tab in ("q_ik", "t_ij", "C_kj", "e_kj", "m_kj", "Time_il"))

    # Every tab must use the same IDs in the same order.
    check_ids(tab, got, want) = got == want || error("$tab IDs do not match: $got vs $want")
    check_ids("Options_j vs t_ij", options, mats["t_ij"][2])
    check_ids("Teams_k vs d_ik", team_ids, teams)
    check_ids("E_i vs d_ik", E_ids, areas)
    check_ids("Cities_i vs d_ik", city_ids, areas)
    check_ids("Locations_l vs H_l_and_J_l", loc_ids, locations)
    check_ids("Time_il cols vs H_l_and_J_l", mats["Time_il"][2], locations)
    for (tab, rows_, cols_) in (("q_ik", areas, teams), ("t_ij", areas, options), ("C_kj", teams, options),
                                ("e_kj", teams, options), ("m_kj", teams, options), ("Time_il", areas, locations))
        check_ids("$tab rows", mats[tab][1], rows_)
        check_ids("$tab cols", mats[tab][2], cols_)
    end

    e = mats["e_kj"][3] .== 1
    status_quo = [find_status_quo(k, current_venue[k], e, opt_place, opt_level, alpha) for k in eachindex(teams)]

    data = VenueData(areas, options, teams, locations,
        d, mats["q_ik"][3], mats["t_ij"][3], mats["C_kj"][3], e, mats["m_kj"][3], mats["Time_il"][3],
        alpha, Q, opt_loc, opt_place, opt_level, Qbar, status_quo, E, H, J_l,
        parameter(pg, "budget_B"), parameter(pg, "outing_cap_mult"),
        parameter(pg, "sigmoid_T0_min"), parameter(pg, "sigmoid_scale_min"), budget_scenarios(pg),
        string.(tg[trows, 2]), string.(og[orows, 4]),
        string.(cg[crows, 2]), string.(cg[crows, 3]), Float64.(cg[crows, 4]),
        [(Float64(cg[r, 6]), Float64(cg[r, 7])) for r in crows],
        string.(lg[lrows, 2]), string.(lg[lrows, 3]),
        [(Float64(lg[r, 5]), Float64(lg[r, 6])) for r in lrows])
    validate(data)
    return data
end

# Status quo = the eligible, zero-cost "Status quo" option at the team's current venue.
# Venue names differ slightly between tabs ("TCO Stadium, Eagan" vs "TCO Stadium (Viking Lakes)"),
# so match on the name before any comma.
function find_status_quo(k, venue, e, opt_place, opt_level, alpha)
    stem = strip(first(split(venue, ",")))
    hits = [j for j in eachindex(alpha) if e[k, j] && alpha[j] == 0 &&
            startswith(opt_level[j], "Status quo") && startswith(opt_place[j], stem)]
    length(hits) == 1 || error("Expected one status-quo option for team $k at '$venue', found $hits")
    return only(hits)
end

# Sigmoid travel cost t_ij from door-to-seat minutes (used for the T0 sensitivity).
function travel_cost(data::VenueData; T0=data.sigmoid_T0, scale=data.sigmoid_scale)
    t_il = @. 1 / (1 + exp(-(data.time_il - T0) / scale))
    return t_il[:, data.opt_loc]
end

# Status-quo demand d_ik * m_k,sq (what current venues attract).
status_quo_demand(data::VenueData) = data.d .* [data.m[k, data.status_quo[k]] for k in eachindex(data.teams)]'

# ---- Validation (fails loudly) -------------------------------------------------

function validate(data::VenueData)
    nI, nJ, nK, nL = length(data.areas), length(data.options), length(data.teams), length(data.locations)
    (nI, nJ, nK, nL) == (N_AREAS, N_OPTIONS, N_TEAMS, N_LOCATIONS) ||
        error("Dimensions are $((nI, nJ, nK, nL)), expected $((N_AREAS, N_OPTIONS, N_TEAMS, N_LOCATIONS))")
    sort(reduce(vcat, data.J_l)) == 1:nJ || error("J_l sets do not partition the options")
    all(data.opt_loc[j] == l for l in 1:nL for j in data.J_l[l]) || error("J_l disagrees with Options_j col B")
    all(in(("Existing", "Candidate")), data.loc_status) || error("Locations_l status must be Existing or Candidate")

    all(sum(data.d, dims=1) .> 0) || error("Some team has zero total demand")
    isapprox(sum(data.E), data.outing_cap_mult * sum(data.d); rtol=1e-6) ||
        error("ΣE = $(sum(data.E)) ≠ $(data.outing_cap_mult) × Σd = $(data.outing_cap_mult * sum(data.d))")
    sq = vec(sum(status_quo_demand(data), dims=2))
    all(data.E .> sq) || error("Outing cap E_i is not above status-quo demand in every area")

    m = data.m
    all(0 .<= m .<= 1) || error("m_kj outside [0, 1]")
    all((m .== 0) .== .!data.e) || error("m_kj is not zero exactly where e_kj = 0")
    all(isapprox.(maximum(m, dims=2), 1)) || error("max_j m_kj ≠ 1 for some team")
    all(isapprox(m[k, j], data.Q[j] / data.Qbar[k]) for k in 1:nK, j in 1:nJ if data.e[k, j]) ||
        error("m_kj ≠ Q_j / Qbar_k")

    vik = findfirst(==("VIK"), data.teams)
    findall(data.e[vik, :]) == [findfirst(==("J01"), data.options)] || error("Vikings must be eligible only for J01")
    maximum(abs.(travel_cost(data) .- data.t)) < 1e-9 || error("t_ij does not match sigmoid of Time_il")
    return true
end

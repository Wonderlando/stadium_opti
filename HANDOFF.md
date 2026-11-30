# Handoff: Twin Cities sports venue MIP in Julia/JuMP

## Goal
Implement and solve a mixed-integer facility-location model that decides, for each Twin Cities pro/college team, which venue option it uses (status quo, renovation, or a new build at a candidate site) under a public budget, minimizing unmet-fan penalties plus fan travel cost. All input data is in `venue_model_data.xlsx` (same folder as this file). Build the code, run the scenarios below, and report results.

## Environment
- Julia + JuMP. Solver: HiGHS (open source). Read Excel with XLSX.jl. Use DataFrames/CSV for output; Plots.jl (or CairoMakie) for one chart.
- Create a project environment (`Project.toml`) so the code is reproducible.
- Read cached cell values from the workbook (it was recalculated before handoff). Do not write back to the workbook.

## Sets
| Symbol | Meaning | Count | IDs |
|---|---|---|---|
| i | demand areas (cities/neighborhoods) | 53 | C01–C53 |
| j | facility options (location × facility type × upgrade level) | 59 | J01–J59 |
| k | teams | 9 | VIK, TWI, WOL, LYN, WIL, FRO, MNU, GOP, AUR |
| l | physical locations | 25 | L01–L25 |
| Jₗ | options at location l | — | `H_l_and_J_l` col D (comma-separated) |

## Workbook layout
Every **matrix tab** has its title in row 1, column IDs in row 3 (starting col B), row IDs in col A starting row 4. Read until the first empty cell in col A (some tabs have notes or totals below a blank row).

| Parameter | Tab | Where |
|---|---|---|
| dᵢₖ **potential** season demand (demand if the team had its best attainable venue) | `d_ik` | matrix i × k |
| mₖⱼ draw multiplier (≤ 1; share of potential demand option j attracts) | `m_kj` | matrix k × j (**row 2 holds Qⱼ; skip it**, headers are in row 3 as usual) |
| Qⱼ quality multiplier, Q̄ₖ best attainable quality | `Options_j` col M; `Teams_k` col M | rows 4–62; rows 4–12 |
| qᵢₖ unmet-fan penalty | `q_ik` | matrix i × k |
| tᵢⱼ travel cost (0–1) | `t_ij` | matrix i × j |
| Cₖⱼ season capacity | `C_kj` | matrix k × j |
| eₖⱼ eligibility (0/1) | `e_kj` | matrix k × j |
| αⱼ public cost per option ($M) | `Options_j` | col A = j, col B = l, **col L** = αⱼ (rows 4–62) |
| Eᵢ outing cap | `E_i` | col A = i, **col E** = Eᵢ (rows 4–56) |
| Hₗ hosting limit | `H_l_and_J_l` | col A = l, col C = Hₗ, col D = Jₗ |
| B budget | `Parameters` | find row where col A = `budget_B`, value in col B |
| Budget scenarios | `Parameters` | table under "Budget scenarios to sweep ($M)": names col A, B col B |

Ignore `alpha_kj` for the budget (it is αⱼ copied per team and double-counts shared venues; see below). Use `Options_j` col L instead.

Look up parameters by name in `Parameters` col A, not by hard-coded row number.

## Formulation (with two corrections to the version in our report)
Decision variables:
- xₖⱼ ∈ {0,1}: team k plays at option j
- yⱼ ∈ {0,1}: option j is built/used (**new**)
- zᵢⱼₖ ≥ 0: season attendance from area i at team k's games at option j
- uᵢₖ ≥ 0: unmet demand

Objective:

  min Σᵢ Σₖ qᵢₖ uᵢₖ + Σᵢ Σⱼ Σₖ tᵢⱼ zᵢⱼₖ

Constraints:
1. Capacity / flow only if chosen: Σᵢ zᵢⱼₖ ≤ Cₖⱼ xₖⱼ  ∀ j, k
2. Demand balance: Σⱼ zᵢⱼₖ + uᵢₖ = dᵢₖ  ∀ i, k
3. **Budget on built options (corrected):** Σⱼ αⱼ yⱼ ≤ B
4. One option per team: Σⱼ xₖⱼ = 1  ∀ k
5. Eligibility: xₖⱼ ≤ eₖⱼ  ∀ k, j
6. Hosting limit: Σₖ Σ_{j∈Jₗ} xₖⱼ ≤ Hₗ  ∀ l
7. Outing cap: Σₖ Σⱼ zᵢⱼₖ ≤ Eᵢ  ∀ i
8. **Link (new):** xₖⱼ ≤ yⱼ  ∀ k, j  and  yⱼ ≤ Σₖ xₖⱼ  ∀ j
9. **One facility per location (new):** Σ_{j∈Jₗ} yⱼ ≤ 1  ∀ l
10. **Draw limit (new):** zᵢⱼₖ ≤ mₖⱼ dᵢₖ xₖⱼ  ∀ i, j, k

How the draw works: dᵢₖ is potential demand, the demand team k would have at its best attainable venue. mₖⱼ = Qⱼ / Q̄ₖ scales it down for lesser options, so a team at its status quo can attract only part of dᵢₖ, and the rest shows up as unmet demand uᵢₖ. Funding a renovation or new build raises mₖⱼ, which lowers uᵢₖ. That's how the budget now changes attendance. Qⱼ = 1 + the new-venue attendance boost from published studies (Parameters rows 35–43); renovations get a fixed share of that boost. With every team at status quo, attendance matches current calibrated attendance. Keep constraint 1 too, because seats still cap sold-out teams. mₖⱼ = 0 wherever eₖⱼ = 0.

Why the corrections: the original budget Σₖ Σⱼ αₖⱼ xₖⱼ charges a shared option twice (Wolves + Lynx, Wild + Frost, MNUFC + Aurora). And without (9), two teams at one location could pick different upgrade levels (Wild "major renovation" while Frost "status quo" at the same arena).

Implementation notes:
- Only create zᵢⱼₖ and xₖⱼ where eₖⱼ = 1 (fixes eligibility structurally and keeps the model small).
- Shared teams each get their own capacity Cₖⱼ at a shared option (they play on different nights). That is intended.
- Keep the original formulation available behind a flag (`corrected=false`) so we can show the difference in the report.

## Runs
1. **Budget sweep:** each scenario in the Parameters table (0, 200, 348, 500, 750, 1000 $M), plus a finer sweep 0–1500 in steps of 50 for the chart.
2. **Joint vs. team-by-team** (key result for the reviewer, who said decisions aren't interdependent): for B = 500, solve (a) the joint model, and (b) each team alone with the other teams fixed at status quo, giving each team the full budget. Report where the choices differ, and the total cost of combining the team-by-team choices (check whether that combination is even budget-feasible).
3. **Sensitivity at B = 500:**
   - outing cap: rescale Eᵢ by factors f ∈ {0.85, 0.92 (current), 1.0}. The workbook's Eᵢ is already 0.92 × potential demand (Σₖ dᵢₖ), so multiply by f / 0.92. Status-quo venues attract 0.83 of potential, so f ≤ 0.83 would freeze attendance and f = 1.0 makes the cap redundant.
   - travel steepness: recompute tᵢⱼ from `Time_il` with sigmoid midpoint T0 ∈ {20, 30, 40} min (scale 8). tᵢⱼ = tᵢₗ for j's location l (`Options_j` col B); tᵢₗ = 1 / (1 + exp(−(Timeᵢₗ − T0)/8)).
   - corrected vs. original formulation.
   - draw on vs. off (off = drop constraint 10 and use dᵢₖ / Q̄ₖ as demand, i.e., the old model). Shows that without draw, attendance is flat in the budget.

## Outputs
Put everything in `results/`:
- `scenario_summary.csv`: one row per run: B, objective, total attendance (Σz), total unmet (Σu), public spend (Σ αⱼ yⱼ), solve time, MIP gap.
- `choices.csv`: per run and team: chosen option j, location name, upgrade level, its αⱼ.
- `binding.csv` for B = 500: which budget, hosting and outing-cap constraints are tight (slack < 1e-6).
- `attendance_vs_budget.png`: total attendance against B from the fine sweep.
- `joint_vs_separate.csv`: table from run 2.
- A short `RESULTS.md` summarizing what changed across budgets, whether the outing cap binds, and joint vs. separate differences.

## Sanity checks (fail loudly if violated)
- Dimensions: 53 areas, 59 options, 9 teams, 25 locations; IDs line up across tabs.
- B = 0 is feasible, and every team stays at a zero-cost option.
- Σᵢ dᵢₖ is positive for every team; Σᵢ Eᵢ ≈ 0.92 × Σᵢₖ dᵢₖ (= 4,299,569), and Eᵢ > status-quo demand Σₖ dᵢₖ mₖ,sq in every area.
- Vikings only ever pick J01 (status quo).
- mₖⱼ ∈ [0, 1], equals 0 exactly where eₖⱼ = 0, and maxⱼ mₖⱼ = 1 for every team.
- At B = 0, total attendance ≤ Σᵢₖ dᵢₖ · mₖ,status quo = 3,876,446 (before seat and outing caps; equals the old status-quo demand).
- Total attendance is non-decreasing in B across the fine sweep.
- In every solution, Σⱼ αⱼ yⱼ ≤ B and at most one yⱼ per location.

## Code structure
- `src/data.jl`: load and validate the workbook into a struct.
- `src/model.jl`: `build_model(data; B, corrected=true, draw=true, Escale=1.0, t=data.t, m=data.m, d=data.d)` returns the JuMP model.
- `src/runs.jl`: scenarios and outputs.
- `run_all.jl`: entry point. `julia --project run_all.jl` should reproduce everything.

Keep the code readable for a class report. Use comments that map each constraint to its number above.

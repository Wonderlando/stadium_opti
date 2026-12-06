# Results: Twin Cities venue MIP

Reproduce with `julia --project run_all.jl` (about 5 min, 257 solves, HiGHS, MIP gap ≤ 1e-6 on every run). It also writes the interactive map in `map/` and the results site (`index.html`). All numbers below come from the CSVs in this folder. Attendance is season attendance from the 7-county metro.

## 1. What changes across budgets

| B ($M) | What gets funded (corrected model, with draw) | Spend | Attendance | Objective |
|---|---|---|---|---|
| 0 | Nothing. Aurora moves to Allianz Field (free, closer) | 0 | 3,876,446 | 4,059,701 |
| 200 | Twins minor (20-yr capital fund) | 200.0 | 4,000,258 | 3,966,112 |
| 348 | Twins major renovation + Target Center minor (Wolves, Lynx) | 300.5 | 4,161,747 | 3,843,307 |
| **500** | **+ Grand Casino Arena minor (Wild, Frost)** | **460.2** | **4,192,841** | **3,820,484** |
| 750 | New Twins ballpark in Bloomington; everything else status quo | 702.2 | 4,299,569 | 3,656,418 |
| 1000 | New Twins ballpark at Upper Harbor, Target Center minor, Gophers renovation, Aurora soccer stadium in Bloomington | 983.7 | 4,299,569 | 3,614,473 |

- **The Twins are the first priority.** Their potential boost is the largest (Q = 1.345 for a new ballpark), so the first $226.5M (major renovation) raises attendance by about 248k. After that come the two shared arenas, where one renovation helps two teams.
- **Attendance reaches the outing cap at B = 750.** From there ΣEᵢ = 4,299,569 is hit in every area, and extra money only lowers travel cost, by moving venues closer to fans (objective 3.66M → 3.53M at B = 1500).
- **Attendance is not monotone in B.** At B = 700 the optimum is a new three-team arena at Upper Harbor (Wolves, Lynx, Wild), with the Twins reverting to status quo. Attendance falls 98k from B = 650. Travel cost falls by more than the unmet-fan penalty rises, so the objective still improves (3,797,661 → 3,773,206). The objective is non-increasing in B across the whole sweep, as it must be.
- **Without the draw multiplier (old model), attendance is flat** at 3,876,446 for every B (orange line in `attendance_vs_budget.png`). Money then buys only travel savings, mainly an Aurora move to Upper Harbor. The draw-off runs also report spending on renovations that change nothing: the objective doesn't charge for spending, so these are ties.

## 2. Does the outing cap bind?

- **At B = 500: no.** None of the 53 areas is at its cap (total slack 106,728 trips). Raising f from 0.92 to 1.0 changes nothing at B = 500.
- **At B ≥ 750: yes, in every area.** Attendance equals ΣEᵢ, so the cap is what stops further gains.
- **Tightening to f = 0.85 matters even at B = 500.** Attendance falls to 3,972,428 and the plan shifts: the Gophers renovation and an Aurora move to Upper Harbor replace the Grand Casino renovation. Teams compete for the same capped trips, so where one team's money goes depends on the others.
- **Other binding constraints at B = 500.** The budget isn't tight ($39.8M unused, because nothing useful fits). The hosting limits at L01–L06 are tight only because each existing venue is already full with its current tenants.

## 3. Joint vs. team-by-team (B = 500)

In the team-by-team runs, each team optimizes alone with the full $500M while the others stay at status quo (Aurora at TCO Stadium). **5 of 9 teams choose differently** (`joint_vs_separate.csv`):

| Team | Joint | Team-by-team |
|---|---|---|
| Wolves, Lynx | Target Center minor renovation ($74M, shared) | Status quo |
| Wild, Frost | Grand Casino Arena minor renovation ($159.7M, shared) | Status quo |
| Gophers | Status quo | New campus arena ($200M) |
| Aurora | Allianz Field (free) | New Upper Harbor soccer stadium ($70.4M) |
| Twins, Vikings, MNUFC | same | same |

Combining the team-by-team choices costs **$496.9M**. That fits the budget, and it satisfies the location and hosting limits. But it is a **worse plan**: objective 3,851,135 vs. 3,820,484 (+30,651), and attendance 4,150,734 vs. 4,192,841 (−42,107 fans per season).

Why the decisions are interdependent:
1. **Shared venues.** A renovation at Target Center or Grand Casino Arena serves two teams for one price. Neither team can justify it alone, and neither can take it while its partner stays at status quo, because a building has only one upgrade level (constraint 9). Part of this is built into the comparison, since the benchmark fixes partners at status quo, but it reflects the real situation: shared buildings need joint decisions.
2. **Budget competition.** Alone, each team sees the whole budget, so the Gophers and Aurora buy upgrades that look good in isolation. Jointly the same money does more at the shared arenas.
3. **Fan competition.** The outing cap means one team's gain partly comes from other teams' fans (see §2, f = 0.85).

## 4. Sensitivity at B = 500

| Run | Change vs. base | Attendance | Objective |
|---|---|---|---|
| Base (corrected, draw, f = 0.92, T0 = 30) | — | 4,192,841 | 3,820,484 |
| Outing cap f = 0.85 | Gophers renovation + Aurora to Upper Harbor replace Grand Casino minor | 3,972,428 | 3,962,585 |
| Outing cap f = 1.0 | none | 4,192,841 | 3,820,484 |
| Travel T0 = 20 / 40 min | none (only the travel-cost level moves) | 4,192,841 | 4,408,211 / 3,027,189 |
| Original formulation | Wolves renovate Target Center while the Lynx stay at status quo there; same split for Wild/Frost at Grand Casino | 4,179,213 | 3,830,893 |
| Draw off | Attendance can't respond to money | 3,876,446 | 2,863,604* |

\*The draw-off objective isn't comparable: it uses status-quo demand, so it has a different unmet-fan baseline.

- **The original formulation produces exactly the problem the correction fixes.** It puts two teams in one building at different upgrade levels, because charging per team makes a shared renovation cost double.
- **The B = 500 plan doesn't depend on the travel sigmoid midpoint.**

## 5. One team per new site

This variant (`one_team_per_new_site=true`) caps every candidate site at one team (Hₗ = 1). Existing venues keep their current tenants, so the Wolves and Lynx can still share Target Center, and the Wild and Frost can still share Grand Casino Arena. A full fine sweep was run under the rule (green line in `attendance_vs_budget.png`).

- **At most budgets nothing changes,** including all named scenarios except $700M. The optimal plan never puts two teams at a new site at those budgets anyway.
- **At B = 700 the rule removes the attendance dip.** Without sharing, the three-team Upper Harbor arena is not allowed. The money goes to renovations instead: Twins major, Target Center minor, Grand Casino Arena major (2026 plan), and the Gophers renovation. Attendance is 4,234,886, versus 4,125,743 with sharing (+109k). The objective is 15,994 worse, because fans travel farther.
- **At B ≥ 1350 the rule costs 28k–38k in objective at the same attendance (the cap).** With sharing, B = 1350 builds a Twins ballpark in Bloomington and a three-team arena (Wolves, Lynx, Wild) in Brooklyn Park; under the rule, the Twins get a ballpark at Upper Harbor and the arenas are renovated instead (Target Center minor, Grand Casino Arena full vision, Gophers). From B = 1400, sharing puts the Wolves, Lynx and Wild in one new Bloomington arena; under the rule only the Wild get it, and the Wolves and Lynx stay at Target Center.
- **Reading the result:** under this model, a shared new arena pays off only through travel savings, and only at budgets most proposals won't reach. Forbidding it gives up a little travel efficiency at high budgets and changes nothing at or below $650M.

## 6. Robust budget: cost overruns

Budget constraint (3) is made robust to public cost overruns with the Bertsimas–Sim budget set (`cost_gamma=Γ`, Lecture 14). Any Γ funded projects can each cost up to σⱼ more than αⱼ. Here σⱼ is 20% of αⱼ for new construction ("New build", "New campus arena", "Rebuild in place") and 10% for renovations; status-quo options have no overrun. The robust constraint stays linear through LP duality: Σ αⱼ yⱼ + Γ p + Σ rⱼ ≤ B, with p + rⱼ ≥ σⱼ yⱼ and p, r ≥ 0. Γ = 0 is the nominal model. Γ = 9 means every funded project overruns (the box set), because no plan funds more than nine. The σⱼ values are an assumption, not sourced. Full table: `robust_summary.csv`.

| B | Γ | Funded options | Nominal cost | Worst-case cost | Attendance | Objective vs Γ = 0 |
|---|---|---|---:|---:|---:|---:|
| 500 | 0 | J04 J06 J09 | 460.2 | 460.2 | 4,192,841 | — |
| 500 | 1–2 | J04 J06 J09 | 460.2 | 482.9 / 498.8 | 4,192,841 | 0.00% |
| 500 | 3, 9 | J04 J06 J14 J45 | 445.9 | 490.2 / 497.6 | 4,177,461 | +0.26% |
| 750 | 0 | J27 | 702.2 | 702.2 | 4,299,569 | — |
| 750 | 1–9 | J04 J06 J10 J14 | 663.0 | 691.8 – 729.3 | 4,234,886 | +3.63% |

- **At $500M, protection is almost free.** The nominal plan (Twins major renovation, Target Center minor, Grand Casino Arena minor) survives any two overruns: $498.8M worst case. It would reach $506.2M if all three ran over. At Γ ≥ 3 the Wild/Frost's minor Grand Casino Arena renovation drops out. The Gophers' Williams Arena renovation and a new Aurora stadium at Upper Harbor come in. That costs 15,380 fans (−0.4%) and 0.26% in objective.
- **At $750M, a single overrun breaks the nominal plan.** The Bloomington ballpark for the Twins ($702.2M) would cost $842.6M if it ran 20% over. With Γ ≥ 1 the model funds four renovations instead: Twins major, Target Center minor, Grand Casino Arena 2026 plan, and Gophers. That plan's worst case is at most $729.3M, even with every project over. It gives up 64,684 fans (−1.5%) and 3.6% in objective. It is the same plan the one-team-per-new-site rule picks at B = 700.
- **On the map,** the "Cost overruns" toggle switches to a fine sweep at Γ = 1 ($0–1,500M, both site rules). Protection also removes the $700M attendance dip: the shared Upper Harbor arena no longer fits, so the plan is the four-renovation one (4,234,886 fans). Across the sweep, protection acts like a budget cut: at most budgets the protected optimum has the same objective as the unprotected optimum $50M lower (below $650M) or $100–150M lower (from $850M, where plans include a new ballpark whose 20% overrun is $140–154M). Attendance reaches the cap at $850M instead of $750M.
- **What drives this:** one big new build carries a large single-project risk. A portfolio of renovations has smaller, lower-variance overruns. Robustness therefore favors renovations, and the plan barely depends on Γ once Γ ≥ 1.

## 7. Does optimization beat simpler planners?

`src/baselines.jl` builds two heuristic plans at every fine-sweep budget (sharing allowed, overruns ignored). Both start from the status quo and apply *changes*: a change moves one team to one eligible option, and teams already at that option's location move with it, so co-tenants upgrade together. Every candidate plan must fit the budget, hosting limits and one facility per location. Each plan is scored exactly: venue choices are fixed and fan flows re-optimized with an LP. So any gap comes from the search, not from a cruder objective.

- **Greedy:** after each step, re-score every possible change and take the biggest improvement; stop when nothing helps. This is a strong heuristic, since it re-solves the fan-flow LP thousands of times.
- **Ranked list:** score each change once against the status quo, rank by gain per $M, then fund down the list while money lasts (each team changes at most once). This is how project-ranking processes typically work.

**How to read the gaps.** About 3.5M of the 4.06M objective at B = 0 is a floor no plan can remove: fans who won't come at any venue, plus unavoidable travel. A gap as a % of the whole objective therefore always looks tiny. We report it two other ways: the **share of the achievable improvement lost** (the gap divided by how much the optimum improves on the B = 0 optimum), and the **extra budget** a heuristic needs before its plan is as good as the optimum, searched in $10M steps up to +$500M. Full table: `baselines_vs_optimal.csv`; chart: `baselines_vs_optimal.png`; on the map, the "Planner" toggle.

| Planner | Optimal at | Worst improvement lost | Typical loss, B ≥ $750M | Extra budget to match |
|---|---:|---:|---:|---|
| Greedy | 25 of 31 budgets | 10.8% (B = 700) | 0–6% | $10–70M where it misses |
| Ranked list | 12 of 31 | 34.9% (B = 800) | 14–35% | $10–110M below $750M; **never** (even +$500M) at all 16 budgets from $750M |

For comparison, the team-by-team plan at $500M (Section 3) loses 12.8% of the achievable improvement, although its gap is only 0.80% of the objective.

- **The ranked list locks in early wins.** The Twins' major renovation has the best gain per dollar (826 per $M), so it is funded first and the Twins can't change again. Every optimal plan from $750M up builds a new Twins ballpark instead; the ranked list never can, so extra money cannot close the gap. It spends the remainder on the Grand Casino Arena full vision ($750–900M) or a new arena (Bloomington at $950M, Upper Harbor from $1,000M).
- **Greedy misses in two ways.** (a) It commits early to the single biggest improvement, usually a large Grand Casino Arena project (J10 or J11), after which the cheaper combination the optimum uses no longer fits (B = 550, 1100–1250). (b) It can't reach multi-team relocations. Moving the Wolves, Lynx and Wild into one new arena takes several moves, and the first of them makes the objective worse on its own (B = 700, 1350).
- **At B = 700 greedy draws 91,609 more fans than the optimum.** The optimum gives them up because its shared arena saves more in travel than the unmet-fan penalty charges, so this gap depends on how q weighs lost fans against travel.
- **The case for the MIP.** A realistic ranking process loses 14–35% of the achievable benefit at every budget from $750M, and no amount of extra money fixes it. A purpose-built greedy gets much closer, but only the MIP can show that (it proves the optimum), and the MIP absorbs new rules (overrun protection, one team per site, the Wild staying in St. Paul) as one-line constraints, where a heuristic would need new move rules for each.

## Caveats

- **Wild leaving St. Paul.** The B = 700 plan and every plan from B = 1350 move the Wild out of St. Paul (to Upper Harbor, Brooklyn Park or Bloomington). The current eligibility matrix allows that. The `e_kj` tab notes that the owner has said the Wild won't leave, which could be imposed by editing `e_kj`.
- **Aurora's status quo.** For the team-by-team benchmark, Aurora's status quo is TCO Stadium (J16), its current venue. At any budget, the joint model moves Aurora to Allianz Field at no cost.
- **Robust `budget_charged`.** For robust runs, `budget_charged` in `scenario_summary.csv` is the dual bound. It can exceed the true worst case because nothing pushes p and r down. Use `worst_case_spend`, which is computed exactly from the plan.
- **Deviation from the handoff.** "Attendance non-decreasing in B" is not a property of this model (see the B = 700 case). The code asserts the objective is non-increasing in B and logs a warning when attendance falls.

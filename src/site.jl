# Static results site: results/index.html (hub) and results/results.html (RESULTS.md rendered).
# Served as-is by the Dockerfile at the repo root (Railway).

using Markdown, CSV, DataFrames

const SITE_FILES = [  # (file in results/, what it is)
    ("scenario_summary.csv", "One row per model run"),
    ("choices.csv", "Chosen option per run and team"),
    ("robust_summary.csv", "Robust budget Γ sweep"),
    ("baselines_vs_optimal.csv", "Greedy and ranked-list planners vs. optimal at every budget"),
    ("joint_vs_separate.csv", "Joint vs. team-by-team plans at \$500M"),
    ("binding.csv", "Budget, hosting and outing-cap slack at \$500M"),
    ("report.tex", "Project report (LaTeX)"),
]

const SITE_CSS = """
:root { --bg:#f3f5f7; --surface:#fff; --ink:#15202b; --muted:#5a6775; --line:#d8dee4; --accent:#257de0;
  --font-display:"Barlow Condensed","Arial Narrow",Arial,sans-serif;
  --font-body:"IBM Plex Sans",-apple-system,"Segoe UI",Roboto,sans-serif;
  --font-data:"IBM Plex Mono",ui-monospace,Menlo,monospace; }
@media (prefers-color-scheme: dark) { :root { --bg:#11161b; --surface:#182029; --ink:#e6ecf1; --muted:#9aa6b2;
  --line:#2a343f; --accent:#338ced; color-scheme:dark; } }
* { box-sizing:border-box; }
body { margin:0; background:var(--bg); color:var(--ink); font:15px/1.55 var(--font-body); }
main { max-width:900px; margin:0 auto; padding:32px 20px 64px; }
h1, h2 { font-family:var(--font-display); line-height:1.1; }
h1 { font-size:2.3rem; margin:0 0 4px; }
a { color:var(--accent); }
.eyebrow { font-family:var(--font-display); text-transform:uppercase; letter-spacing:.12em; color:var(--muted); font-weight:600; }
.card { display:block; background:var(--surface); border:1px solid var(--line); border-radius:10px; padding:16px 18px;
  margin:12px 0; text-decoration:none; color:inherit; }
.card:hover { border-color:var(--accent); }
.card strong { font-family:var(--font-display); font-size:1.35rem; color:var(--accent); }
img { max-width:100%; border:1px solid var(--line); border-radius:10px; background:#fff; }
table { border-collapse:collapse; font-size:.9rem; margin:12px 0; display:block; overflow-x:auto; }
th, td { border-bottom:1px solid var(--line); padding:6px 10px; text-align:left; }
td.num, th.num { text-align:right; font-variant-numeric:tabular-nums; }
code { font-family:var(--font-data); font-size:.88em; }
"""

page(title, body) = """
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Barlow+Condensed:wght@600;700&family=IBM+Plex+Mono&family=IBM+Plex+Sans:wght@400;600&display=swap">
<style>$SITE_CSS</style></head>
<body><main>
$body
</main></body></html>
"""

# Optimal vs. the two heuristic planners: chart plus one summary row per planner; empty if no CSV.
function baselines_section(outdir)
    path = joinpath(outdir, "baselines_vs_optimal.csv")
    isfile(path) || return ""
    t = CSV.read(path, DataFrame)
    function summary_row(name, label)
        lost, extra = t[!, "$(name)_lost_share_pct"], t[!, "$(name)_extra_budget"]
        matched = count(<=(1e-6), t[!, "$(name)_gap_pct"])
        never = count(ismissing, extra)
        worst_extra = maximum(skipmissing(extra); init=0.0)
        extra_text = "up to \$$(round(Int, worst_extra))M" * (never > 0 ? "; not even with \$500M more at $never budgets" : "")
        return "<tr><td>$label</td><td class=\"num\">$matched of $(nrow(t))</td>" *
               "<td class=\"num\">$(round(maximum(lost), digits=1))%</td><td>$extra_text</td></tr>"
    end
    return """
    <h2>Does optimization beat simpler planners?</h2>
    <p>Two heuristics start from today's venues. <b>Greedy</b> re-scores every possible change after each step and
    takes the biggest improvement. <b>Ranked list</b> scores each change once, then funds them in order of gain per
    \$M while the budget lasts, like a typical project-ranking process. Gaps are measured against the improvement
    public money can buy (not the whole objective, most of which no plan can change) and as the extra budget a
    heuristic needs to do as well as the optimal plan. Every budget is in
    <a href="baselines_vs_optimal.csv">baselines_vs_optimal.csv</a>; the map's "Planner" toggle shows the plans.</p>
    <img src="baselines_vs_optimal.png" alt="Share of the achievable improvement lost by each heuristic, by budget">
    <table><tr><th>Planner</th><th class="num">Optimal at</th><th class="num">Worst improvement lost</th>
    <th>Extra budget needed to match</th></tr>
    $(summary_row("greedy", "Greedy"))
    $(summary_row("ranked", "Ranked list"))
    </table>
    """
end

function hub_body(outdir)
    files = join(("<li><a href=\"$f\" download>$f</a> — $desc</li>" for (f, desc) in SITE_FILES
                  if isfile(joinpath(outdir, f))), "\n")
    return """
    <div class="eyebrow">15.C57 project · Wentz &amp; Do</div>
    <h1>Twin Cities Venue Plan</h1>
    <p>A mixed-integer model of where the Twin Cities' nine pro and college teams should play,
    given a public budget, to maximize metro attendance net of travel burden.</p>
    <a class="card" href="map/index.html"><strong>Interactive map →</strong><br>
      Chosen venues at every budget, with team moves and the one-team-per-new-site rule.</a>
    <a class="card" href="results.html"><strong>Results write-up →</strong><br>
      Budget sweep, joint vs. team-by-team, sensitivity, and the robust budget.</a>
    <h2>Attendance vs. public budget</h2>
    <img src="attendance_vs_budget.png" alt="Season attendance versus public budget, with and without the draw term">
    $(baselines_section(outdir))
    <h2>Data downloads</h2>
    <ul>
    $files
    </ul>
    """
end

function export_site(outdir)
    md = Markdown.parse_file(joinpath(outdir, "RESULTS.md"))
    write(joinpath(outdir, "results.html"),
          page("Results: Twin Cities venue MIP", "<p><a href=\"index.html\">← Back</a></p>\n" * Markdown.html(md)))
    write(joinpath(outdir, "index.html"), page("Twin Cities Venue Plan", hub_body(outdir)))
    println("Site: $(joinpath(outdir, "index.html"))")
end

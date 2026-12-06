# Twin Cities venue MIP

Julia/JuMP + HiGHS model of where the Twin Cities' sports teams should play under a public budget.

- Run everything: `julia --project run_all.jl` (about 4 min). Outputs land in `results/`, including the site (`results/index.html`).
- Tests: `julia --project test/runtests.jl`

## Deploy the results site on Railway

The `Dockerfile` serves the committed `results/` folder with Caddy. Julia does not run on the server.

1. In Railway: **New Project → Deploy from GitHub repo**, pick this repo. Railway detects the `Dockerfile`.
2. In the service's **Settings → Networking**, click **Generate Domain**.
3. To update the site, rerun `run_all.jl` locally, commit `results/`, and push. Railway redeploys on push.

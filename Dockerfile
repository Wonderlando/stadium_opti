# Railway deploy: serves the precomputed results/ folder as a static site (no Julia here).
# Regenerate results locally with `julia --project run_all.jl`, then commit and push.
FROM caddy:2-alpine
COPY results/ /srv/
CMD caddy file-server --root /srv --listen :${PORT:-8080}

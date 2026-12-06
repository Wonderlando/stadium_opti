# Interactive map export: results/map/index.html, with OpenStreetMap basemap tiles and team logos beside it.

using JSON, Downloads

const MAP_TEMPLATE = joinpath(@__DIR__, "map_template.html")
const ASSETS_DIR = joinpath(@__DIR__, "..", "assets")
const TILE_URL = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
const TILE_USER_AGENT = "stadium-opti-class-project/1.0 (one-time basemap fetch)"
const LOGO_EXTENSIONS = (".svg", ".png", ".webp", ".jpg")

# Map views: lat/lon bounds and the OSM zoom level whose tiles back them.
const MAP_VIEWS = [
    (id="metro", label="Whole metro", lat=(44.60, 45.27), lon=(-93.79, -92.87), zoom=11),
    (id="mpls", label="Downtown Minneapolis", lat=(44.963, 44.997), lon=(-93.306, -93.218), zoom=14),
    (id="stp", label="St. Paul", lat=(44.905, 44.968), lon=(-93.21, -93.08), zoom=13),
]

# Web Mercator: (lat, lon) -> fractional tile coordinates at zoom z.
function tile_xy(lat, lon, z)
    n = 2.0^z
    φ = deg2rad(lat)
    return (lon + 180) / 360 * n, (1 - log(tan(φ) + sec(φ)) / π) / 2 * n
end

# Every tile that overlaps a view's bounds.
function view_tiles(v)
    x0, y0 = tile_xy(v.lat[2], v.lon[1], v.zoom)  # north-west corner
    x1, y1 = tile_xy(v.lat[1], v.lon[2], v.zoom)  # south-east corner
    return [(v.zoom, x, y) for y in floor(Int, y0):floor(Int, y1) for x in floor(Int, x0):floor(Int, x1)]
end

tile_file((z, x, y)) = "$(z)_$(x)_$(y).png"

# Download missing tiles into assets/basemap once; later runs reuse the saved files.
function ensure_tiles(tiles; dir=joinpath(ASSETS_DIR, "basemap"))
    mkpath(dir)
    todo = filter(t -> !isfile(joinpath(dir, tile_file(t))), tiles)
    isempty(todo) || println("Downloading $(length(todo)) OpenStreetMap tiles to $dir")
    for (z, x, y) in todo
        url = replace(TILE_URL, "{z}" => z, "{x}" => x, "{y}" => y)
        Downloads.download(url, joinpath(dir, tile_file((z, x, y))); headers=["User-Agent" => TILE_USER_AGENT])
        sleep(0.2)  # stay well inside the OSM tile usage policy
    end
    return dir
end

# assets/logos/<TEAM>.<ext>, or nothing (the page then shows a lettered badge).
function find_logo(team; dir=joinpath(ASSETS_DIR, "logos"))
    for ext in LOGO_EXTENSIONS
        f = joinpath(dir, team * ext)
        isfile(f) && return f
    end
    return nothing
end

function map_payload(data::VenueData, summary, choices, logos)
    choice_of(run) = Dict(r.team => r.option for r in eachrow(choices[choices.run .== run, :]))
    sweep(group) = [Dict("B" => r.B, "att" => r.attendance, "spend" => r.spend, "obj" => r.objective,
                         "worst" => r.worst_case_spend, "choice" => choice_of(r.run))
                    for r in eachrow(summary[summary.group .== group, :])]
    return Dict(
        "views" => [Dict("id" => v.id, "label" => v.label, "lat" => v.lat, "lon" => v.lon, "zoom" => v.zoom,
                         "tiles" => [[x, y] for (_, x, y) in view_tiles(v)]) for v in MAP_VIEWS],
        "areas" => [Dict("id" => data.areas[i], "name" => data.area_name[i], "group" => data.area_group[i],
                         "pop" => data.area_pop[i], "lat" => data.area_latlon[i][1], "lon" => data.area_latlon[i][2])
                    for i in eachindex(data.areas)],
        "locs" => [Dict("id" => data.locations[l], "name" => data.loc_name[l], "status" => data.loc_status[l],
                        "lat" => data.loc_latlon[l][1], "lon" => data.loc_latlon[l][2]) for l in eachindex(data.locations)],
        "opts" => Dict(data.options[j] => Dict("loc" => data.locations[data.opt_loc[j]], "type" => data.opt_type[j],
                                               "level" => data.opt_level[j], "alpha" => data.alpha[j])
                       for j in eachindex(data.options)),
        "teams" => [Dict("id" => k, "name" => data.team_name[n], "logo" => logos[k]) for (n, k) in enumerate(data.teams)],
        "status_quo" => Dict(data.teams[k] => data.options[data.status_quo[k]] for k in eachindex(data.teams)),
        "rules" => [Dict("id" => "shared", "label" => "Sharing allowed"),
                    Dict("id" => "one_team", "label" => "One team per new site")],
        "overruns" => [Dict("id" => "nominal", "label" => "Ignored"),
                       Dict("id" => "robust", "label" => "Protected (Γ = $FINE_SWEEP_GAMMA)")],
        # one fine sweep per (site rule, overrun setting), keyed "rule|overrun"
        "sweeps" => Dict("shared|nominal" => sweep("fine_sweep"),
                         "one_team|nominal" => sweep("fine_sweep_one_team"),
                         "shared|robust" => sweep("fine_sweep_robust"),
                         "one_team|robust" => sweep("fine_sweep_one_team_robust"),
                         "greedy" => sweep("greedy_fine_sweep"),
                         "ranked" => sweep("ranked_fine_sweep")),
        "planners" => [Dict("id" => "optimal", "label" => "Optimal (MIP)"),
                       Dict("id" => "greedy", "label" => "Greedy"),
                       Dict("id" => "ranked", "label" => "Ranked list")],
        "cap" => sum(data.E))
end

"""
Write results/map/index.html plus tiles/ and logos/ beside it, from the run tables
(scenario_summary and choices; the map shows the draw-on fine sweeps under both site rules, with and
without the robust budget). The folder is self-contained:
open index.html locally, or publish the folder as a page.
"""
function export_map(data::VenueData, summary, choices; outdir)
    mapdir = joinpath(outdir, "map")
    rm(mapdir; force=true, recursive=true)
    mkpath(joinpath(mapdir, "tiles"))

    tiles = unique(reduce(vcat, view_tiles.(MAP_VIEWS)))
    src = ensure_tiles(tiles)
    foreach(t -> cp(joinpath(src, tile_file(t)), joinpath(mapdir, "tiles", tile_file(t))), tiles)

    logos = Dict{String,Union{String,Nothing}}()
    for k in data.teams
        f = find_logo(k)
        if f === nothing
            logos[k] = nothing
        else
            mkpath(joinpath(mapdir, "logos"))
            cp(f, joinpath(mapdir, "logos", basename(f)))
            logos[k] = "logos/" * basename(f)
        end
    end

    json = replace(JSON.json(map_payload(data, summary, choices, logos)), "</" => "<\\/")  # safe inside <script>
    write(joinpath(mapdir, "index.html"), replace(read(MAP_TEMPLATE, String), "__DATA__" => json))
    missing_logos = [k for k in data.teams if logos[k] === nothing]
    isempty(missing_logos) || println("Map: no logo file for $(join(missing_logos, ", ")) (add assets/logos/<TEAM>.png or .svg)")
    return mapdir
end

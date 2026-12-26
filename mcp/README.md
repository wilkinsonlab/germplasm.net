# Germplasm.NET MCP server

An [MCP](https://modelcontextprotocol.io) server that lets AI agents (Claude, Hermes, and others) answer
questions about plant genetic resources and their conservation: germplasm banks, plant names, where and
when species are found, and their conservation status.

The FLAIR-GG Virtual Platform is one of its data sources, alongside public services such as World Flora
Online, GBIF and iNaturalist, with Spanish sources (IEPNB, MITECO) to come. It talks to each of them
over its public API, so it can be deployed separately from any of them.

Status: **0.8.2, released 2026-12-26** (tag `mcp-v0.8.2`, image `markw/germplasm-net-mcp:0.8.2`), not yet
deployed; 0.8.1 is live at https://vp.linkeddata.systems/mcp. This server is the only home of the FLAIR-GG MCP tools: the VP's own copies
were removed in VP 0.4.15, and its old address (`/flair-gg-vp-server/mcp`) redirects here. 0.2.0 added the first
gap-analysis tools, `map_layers` and `assign_units`; 0.3.0 completes the chain with `occurrence_points` and
`unit_coverage`, so a whole gap analysis runs through the tools (the Skill:
[`skills/gap-analysis/SKILL.md`](../skills/gap-analysis/SKILL.md)). 0.4.0 reads shapefile layers (MITECO's
vegetation series and Natura 2000 sites, GADM's shapefiles); 0.5.0 reads raster layers (grids) through a WCS or
as GeoTIFF files, with our [`geotiff`](https://rubygems.org/gems/geotiff) gem, so MITECO's mean annual
precipitation gives each point a value in mm. 0.6.0 adds `elc_map`: an ecogeographic land characterization
(ELC) map of an area, as CAPFITOGEN makes it, whose key `assign_units` takes as a layer. 0.7.0 adds map pages:
each `unit_coverage`, `assign_units` and `elc_map` result has a web map, for choosing where to collect (see
[Map pages](#map-pages)). 0.8.0 publishes the map pages as a data service of their own, for the VP.

Every tool is also a plain data service at its own address, `/mcp/tools/<name>` (GET with query parameters,
or POST with the arguments as JSON), with its own OpenAPI document and its own DCAT record in the Lean FDP
[Germplasm-NET/germplasm-net-tools](https://germplasm-net.github.io/germplasm-net-tools/). MCP is the way in
for AI chat. Tools that save files answer with a dated snapshot; repeats within 24 hours reuse it.

### Relation to the FLAIR-GG repository

The two projects share **no code**. You need only this repository to build and run this server, and only
the FLAIR-GG repository to build and run the VP:

- The VP's `docker-compose.yml` runs this server from its **published image** on Docker Hub, not from source.
- This server reaches FLAIR-GG (the VP, the banks, the FDP Index) only over their public HTTP APIs. The
  `flair_gg/` folder here is this server's client for them; it is not FLAIR-GG code.
- Some helpers exist in both projects as separate copies (SPARQL, HTTP, nanopubs). A shared gem may
  replace them later (see `TODO.md`).

## Tools

| Tool | What it does | Folder (source) |
|---|---|---|
| `wfo_name_match` | Maps plant names (or WFO IDs) to World Flora Online taxa, with a confidence per name | `wfo/` (World Flora Online) |
| `keyword_search` | Finds FLAIR-GG catalogs, datasets and data services by keyword | `flair_gg/` (FLAIR-GG VP) |
| `species_location` | Collecting-site coordinates of a species' samples in every FLAIR-GG bank, converted to decimal degrees; saves every row, the answer and a nanopub in the LDP | `flair_gg/` (the banks) |
| `iucn_endangerment_status` | The IUCN categories every FLAIR-GG bank lists for its species, with counts per category; saves every row, the answer and a nanopub in the LDP | `flair_gg/` (the banks) |
| `sparql_query` | Read-only SPARQL over the FDP Index (the Lean FDP Index; no token needed) | `flair_gg/` (FDP Index) |
| `map_layers` | Lists the maps (layers) points can be placed in, e.g. provinces or protected sites, from DCAT records in the FDP Index | `map_layers/` (FDP Index) |
| `assign_units` | Places points in a layer's units, reading the map from its publisher's own files or web service (or an alternative publisher's, when the first cannot be read); takes the points by key or written out; saves a CSV, the answer and a nanopub acknowledging the map | `map_layers/` (the publishers) |
| `occurrence_points` | Saves every GBIF occurrence of a species in one or more areas (country, GADM area or place name) and returns the key, for `assign_units` | `gbif/` (GBIF) |
| `unit_coverage` | Gap analysis: compares two `assign_units` results (wild occurrences, bank accessions) unit by unit: coverage, the gaps with their centres, units only the banks have | `map_layers/` (saved results) |
| `elc_map` | Makes an ecogeographic land characterization (ELC) map of an area, as CAPFITOGEN does: cells clustered on climate, terrain and soil, each category a combination. Saves it as a GeoTIFF whose key `assign_units` takes as a layer. Takes minutes, so it runs in the background and answers "running" until done | `elc/` (CHELSA, SoilGrids, IGN) |
| `collection_timing` | When to collect a species in Spanish areas: bank collecting dates, GBIF and iNaturalist by month, with a chart; saves the records, the answer and a nanopub in the LDP | `germplasm_bank_utilities/` (the banks, `gbif/`, `inaturalist/`) |

`GET /` lists the tools with their one-line summaries. `GET /charts/collection-timing.svg?d=...` and
`GET /charts/collection-timing/<key>.svg` draw `collection_timing`'s chart. `GET /mcp/maps/<key>` is the map
page of a saved result (see [Map pages](#map-pages)), and `GET /mcp/maps?key=<key>` answers with its address.

### Answer size, and what it costs

Every answer is read by a language model, which is paid for by the token. So **each answer is kept under
about 12,000 tokens** (about 36,000 characters of JSON; `core/answer_budget.rb`). At about **$4 per million
input tokens** (an estimate for current large models, December 2026; prices differ between models and
change), reading one answer costs **at most about $0.05**, and most cost far less. Sizes measured on 25
December 2026, as tokens estimated at 3 characters each:

| Call | About |
|---|---|
| `keyword_search` for a genus ("Narcissus") | 300 tokens |
| `species_location` for one species ("Papaver rhoeas", 5 records) | 750 tokens |
| `map_layers`, all layers | 1,000 tokens |
| `collection_timing`, one province | 2,000 tokens |
| `species_location` for a genus ("Narcissus", 86 records) | 6,700 tokens |
| `sparql_query`, 100 rows | 6,500 tokens |
| `keyword_search` matching nearly everything | 7,700 tokens |
| `iucn_endangerment_status` (447 species; shortened) | 12,000 tokens |

When the data would make an answer longer, the answer is shortened and says so in `notes`, with how many rows
were left out:
- `species_location`, `iucn_endangerment_status`, `assign_units` and `collection_timing` save the complete
  result in the LDP (CSV, JSON and a nanopub) under a key; the answer keeps the summary (counts are always
  complete) and as many rows as fit. Programs and notebooks read the full rows from the saved CSV.
- `keyword_search` and `sparql_query` show the first matches, the total, and how to see the rest (a more
  specific keyword; COUNT, LIMIT or OFFSET).

The same answer comes back through MCP and through each tool's own web address. The server logs each
answer's size, with a warning if one is ever over the limit.

### Passing results between tools: keys

A model never needs to copy data from one answer into the next call. Tools that save their results return
`files.key`, and the tools that build on them take that key:

```
occurrence_points ─┐ points_key                     occurrences_key
species_location ──┴──────────> assign_units (layer) ──────────────> unit_coverage
                                                    accessions_key
```

So a gap analysis is complete even when every answer the model sees is shortened: the counting happens on
the server, on every point. Measured on 25 December 2026, Papaver rhoeas in Alberto Cámara's five
autonomous communities, against the IEPNB provenance regions:

| Step | Answer | Time |
|---|---|---|
| `occurrence_points` (9,110 GBIF points) | 1,755 characters | 24 s |
| `species_location` (5 accessions) | 2,547 characters | 5 s |
| `assign_units`, the 9,110 points | 4,369 characters | 22 s |
| `assign_units`, the 5 accessions | 2,863 characters | 2 s |
| `unit_coverage` (30 regions with occurrences, 5 covered: 16.7%) | 5,861 characters | under 1 s |

The coverage was checked independently from the saved CSVs with pandas (same 30 regions, 5 covered).
Keys name files in this server's own LDP folder only; a key from another server cannot be read.

### Map pages

`unit_coverage`, `assign_units` and `elc_map` answer with `files.map`, a web page at `/mcp/maps/<key>`
(Mark, 2026-12-25: the biologists choose which gaps to sample by how easy the sites are to reach, past local
laws and private or public land, so they need to see the gaps on a map and zoom in). The page is drawn from
the files the result saved; nothing new is stored, and the model only passes on the link. It shows:

- the units coloured by status (gap, in three shades by number of occurrences; covered; banked only; no
  points), the wild occurrences and the bank accessions on top, and the ten largest gaps numbered, each on a
  real occurrence (the one nearest the middle of the gap's occurrences);
- the area where the occurrences were searched, outlined from GADM's own file, with the rest faded: a unit's
  status says nothing about places nobody searched;
- background maps loaded by the browser from their publishers: IGN's map and PNOA aerial photos (CC BY 4.0)
  with IGN's place names, and OpenStreetMap;
- for a click on any cell of an ELC map: its category, status, counts, and what it is like (each variable's
  mean and range); for any point: GBIF's record (with its coordinate uncertainty drawn) or the bank's
  accession (with its coordinates as the bank wrote them); everywhere: the coordinates, and links for
  directions, OpenStreetMap or a phone's maps app;
- every file each step saved, nanopublications included, and the gaps, accessions and occurrences in gaps
  as GPX and KML waypoints for the field; "Where am I?" on a phone.

The ELC categories are sent as a PNG in Web Mercator rows whose pixels carry the category numbers (red × 256
+ green); the page colours it and reads clicks from it. For layers of outlines (provinces, Natura 2000...)
the points are coloured by their unit, but the outlines are not drawn yet. The page uses Leaflet 1.9.4,
served from this server (`maps/assets/leaflet/`, with its licence and checksum), under a strict Content
Security Policy. Like the charts, map pages need no token: they show files that are already public.

The map pages are a data service of their own, like every function here: `GET /mcp/maps?key=<key>` answers with
the page's address as JSON (`map_page`, with the result's `title`, `kind`, `map`, `data` and, when there are
points, `field_waypoints`). It is the endpoint of the map pages' DCAT record (`map_page` in
Germplasm-NET/germplasm-net-tools, type `flair:Map_page`, under EDAM "Visualisation"), so the FLAIR-GG Virtual
Platform lists it, and anyone holding a key can find the page there. Its OpenAPI document is `map_page.json`,
written by `bin/write_tool_openapi.rb`.

## Running it

```
cp .env.example .env      # then edit
docker compose up -d
```

The server listens on `127.0.0.1:${MCP_PORT}` (default 4568). Put a reverse proxy in front of it for
HTTPS. The MCP endpoint is `POST /mcp` (Streamable HTTP, plain request/response).

| Setting (`.env`) | Meaning |
|---|---|
| `MCP_PORT` | Host port, published on 127.0.0.1 only. Default 4568. |
| `MCP_TOKEN` | Optional. If set, every call must send `Authorization: Bearer <MCP_TOKEN>`. If empty, the endpoint is open: the tools read public data, and Claude.ai connectors cannot send a fixed token. |
| `MCP_CORS_ORIGIN` | Default `*`: browsers may call `/mcp`, so notebooks running in the browser (JupyterLite) can use the tools. Set one origin to narrow it, or leave it empty to send no CORS headers, e.g. if the reverse proxy adds its own (two `Access-Control-Allow-Origin` headers make browsers refuse). |
| `FLAIR_GG_VP_URL` | Optional. The FLAIR-GG VP's address. The default is the public one. |
| `GERMPLASM_INDEX_SPARQL` | Optional. The SPARQL endpoint of the FDP Index that lists the banks and the map layers. Default https://germplasm.linkeddata.systems/sparql. The older name `FLAIR_GG_INDEX_SPARQL` still works. |
| `GERMPLASM_INDEX_TOKEN` | Optional. A bearer token for the FDP Index, sent only when set. The Lean FDP Index needs none. The older name `FLAIR_GG_INDEX_TOKEN` still works. |
| `PUBLIC_URL` | This server's public HTTPS address (with its path, if proxied under one). Chart links are built from it; without it, `collection_timing` gives no chart link. |
| `LDP_HOST`, `LDP_USERNAME`, `LDP_PASSWORD` | This server's own account in a Virtuoso LDP (WebDAV), where `collection_timing` saves `<key>.csv`, `<key>.json` and `<key>.trig`. Without host and username nothing is saved; the tool still answers and says so. |
| `MAP_LAYERS_CACHE` | Where downloaded map files are kept (default: a folder in the system's temporary folder). Mount a volume here to keep them across restarts. The index of saved snapshots is kept here too (`snapshot-index.json`), so a repeat after a restart still reuses them. |
| `SNAPSHOT_INDEX` | Optional: another file for that index. With neither this nor `MAP_LAYERS_CACHE`, it is kept in memory only. |
| `MAP_LAYERS_REVALIDATE_HOURS`, `MAP_LAYERS_MAX_MB` | How long a downloaded map is used before asking its publisher whether it changed (default 24), and the largest file accepted (default 500). |
| `LDP_FOLDER` | Default `/DAV/home/<LDP_USERNAME>/`. Must be publicly readable: users and their notebooks open the links. |

## Developing

Ruby 3.2. Tests use WebMock, so they never reach the real services.

```
bundle install
bundle exec rspec
bundle exec rubocop
```

Layout: one folder per data source, plus `core/`.

```
core/        the MCP protocol, the Tool base class, the server instructions, HTTP, SPARQL and the
             Germplasm.NET FDP Index, the LDP store, nanopubs
wfo/         World Flora Online: client.rb + its tool
flair_gg/    FLAIR-GG: client.rb (VP API, banks, FDP Index) + its tools and helpers
gbif/        GBIF: client.rb (taxon match, GADM areas, occurrence facets and records)
inaturalist/ iNaturalist: client.rb (taxa, places, histograms, observations; ~1 request/second)
germplasm_bank_utilities/
             tools that combine sources for bank curators: collection_timing and its helpers
map_layers/  maps described in DCAT, read from their publishers: discovery, readers (GeoJSON, WFS, zip),
             point-in-polygon, a disk cache, and the map_layers and assign_units tools
spec/        the same folders
```

- `core/` holds the MCP protocol (JSON-RPC written by hand, no SDK) and the `Mcp::Tool` base class.
  It is adapted from the CBGP-Databases project, and nothing in it knows a data source.
  `core/http.rb` sends JSON over HTTP using Ruby's own `Net::HTTP`. It separates "the service did not
  answer" (`Http::Unavailable`) from "it answered badly" (`Http::Error`), and follows redirects on GET.
  `core/ldp_store.rb` writes public files to the LDP; `core/nanopub.rb` writes nanopublications as TriG
  by hand (no RDF gems in the image; the specs read them back with `rdf-trig`, a test-only gem).
- **In a source folder**, `client.rb` talks to that source and knows nothing about MCP. Each of the
  other files is either a tool or a helper the tools share (e.g. `flair_gg/coordinate_parser.rb`). A tool declares a `summary` (one line, at most 140 characters, always shown
  first), a `description`, and parameters whose guidance goes in their JSON schema. It turns the
  client's errors into messages the agent can act on, and registers itself when its file loads.
  `spec/core/tool_descriptions_spec.rb` checks these rules for every tool.
- **To add a source**, make its folder and add its name to `SOURCES` in `germplasm_net.rb`. Folder
  names use underscores (`flair_gg`), because Ruby ties them to module names (`FlairGg`).

The Docker image has two stages: compilers stay in the build stage, and the image runs as a non-root
user. It uses the same `ruby:3.2-slim` base as the FLAIR-GG VP image.

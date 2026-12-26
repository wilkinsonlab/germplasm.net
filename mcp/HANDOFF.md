# Handoff: Germplasm.NET MCP server, gap-analysis work

A public, running log of where this work stands, so anyone (Alberto, a new contributor, or their own Claude
Code session) can pick it up. Read this first, then `README.md` (how the server works) and `TODO.md` (open
items). It is updated at every commit of this work. Last update: **2026-12-25**.

> If you are a Claude Code session: read this whole file before changing anything here, check the "State"
> section against `git log`, and keep this file current as you work (newest state first; facts, not plans).

## What we are building, and why

Alberto's notebook `coordinates_by_species_Papaver_rhoeas.ipynb` (repo
[Acb897/FLAIR-GG-Ecology-Paper-Filtering-Jupyter-Notebook](https://github.com/Acb897/FLAIR-GG-Ecology-Paper-Filtering-Jupyter-Notebook))
does an **ex situ conservation gap analysis**. It compares where a species grows wild (GBIF occurrences) with
where the banks collected it (FLAIR-GG accessions), unit by unit, for several maps: provinces and
municipalities (GADM), Natura 2000 sites, potential vegetation series and precipitation (MITECO), and
genetic provenance regions (IEPNB). Coverage = the share of units with wild occurrences that also have at
least one accession.

Mark Wilkinson's direction (2026-12-24):

- **The notebook is one example, not the whole job.** Gap analysis becomes a **Skill** (a `SKILL.md`
  instruction file for an AI agent) that **composes small, reusable MCP tools**, each doing one job. The
  same tools will serve other analyses. The next one planned is **recuperation**: what did we lose (for
  example in a forest fire), and which banked accessions could replace it.
- **Global, not Spanish.** The tools must not hard-code Spanish maps. Map layers are **described in DCAT and
  discovered at run time** through the Germplasm.NET FDP Index (and later the VP's search). Each layer's
  files are **pulled from the publisher's own web address**, not copied into this server, and every result
  acknowledges its sources in a nanopublication. Where a government already publishes DCAT records (MITECO
  and datos.gob.es do), we **wrap** them in a small Lean FDP rather than re-describe them.
- **The Spanish layers from the notebook are the first working case**, and the notebook's own figures are
  the test (Papaver rhoeas, 5 communities: province 21.1%, municipality 0.5%, vegetation series 11.4%,
  provenance region 14.3%).
- **Engine:** Ruby inside this server. **Reuse maintained gems where they exist** (Mark, 2026-12-24: "Reuse
  is a core principle of my group, so we need to walk-the-talk!"; see "Gems" below); hand-write only what no
  gem covers. No native GIS libraries and no new containers (every container and native library has to be
  security-scanned and patched before deployment).
- **Order of work:** the layer machinery first; then the end-to-end gap analysis; then recuperation; finally,
  tune the Skill so that short, plain instructions are enough, first in Claude, then in Hermes (a smaller
  model).
- **Verification:** automated tests (rspec) on tiny hand-made map files, because real downloads are flaky
  and move around. Also a **copy of Alberto's notebook** (to go in `examples of use/` at the repo root),
  whose cells are replaced one by one with calls to the new tools, so that progress can be watched and
  compared. Mark deploys the server at checkpoints so the notebook can call the real tools.
- **The notebook copy is a plain Jupyter notebook**, not JupyterLite (Mark, 2026-12-24). JupyterLite was
  chosen for the VP, where a click opens the notebook in the browser; a stand-alone notebook has fewer
  constraints and needs no web infrastructure. It lives in `../examples-of-use/gap-analysis/`.
- **The layers' Lean FDP** is the GitHub repository
  [`Germplasm-NET/germplasm-net-map-layers`](https://github.com/Germplasm-NET/germplasm-net-map-layers)
  (Mark set it up from the FDP template on 2026-12-24), harvested by the Germplasm.NET FDP Index
  (`germplasm.linkeddata.systems`). New layers are added there, as DCAT records. MITECO's two
  vegetation maps (Peninsula with the Balearics; the Canaries) get **one parent record** joining them, so
  that one layer covers all of Spain.
- **Cherry on top:** the released `collection_timing` tool answers the question after a gap analysis:
  *when* to collect in each uncovered unit. The Skill's last step will point to it.

## The design in one picture

```
 Skill (SKILL.md)  "where are the gaps for species X in region R?"
   |
   |-- occurrence_points   GBIF records of X in R            -> point-set key      (0.3.0)
   |-- species_location    bank accessions of X              -> point-set key      (0.2.6; its saved CSV
   |                                                                                is read as points)
   |-- map_layers          which layers cover R? (DCAT)      -> layer list         (0.2.0)
   |-- assign_units        point-set key + layer             -> saved key          (0.2.0; keys 0.3.0)
   |-- unit_coverage       two assign_units keys: coverage,  -> summary + key      (0.3.0)
   |                       the GAPS (with centres)
   |-- collection_timing   when to collect in a gap          -> summary + key      (released earlier)
   `-- points_within / similar_accessions                     (slice 3: recuperation)
```

Tools pass **keys** to each other (files saved in the LDP), not long lists, because agents garble long data
and answers are shortened to stay within about 12,000 tokens. The Skill is
[`../skills/gap-analysis/SKILL.md`](../skills/gap-analysis/SKILL.md). An `accession_points` tool turned out
to be unnecessary: `species_location` already saves the banks' points, with decimal coordinates.

## Where things are

| Path | What it is |
|---|---|
| `map_layers/geometry.rb` | `Feature` (a unit: attributes, rings, bounding box) and point-in-polygon by the even-odd rule over all rings, so holes and islands need no special cases. `EdgeStrips` (0.4.0) files a detailed outline's edges into horizontal strips, so each point is tested against the few edges at its height (vegetation series: 118 s to 0.8 s for 9,110 points) |
| `map_layers/selection.rb` | What a reader keeps: attributes, an attribute filter (e.g. Natura 2000 `TIPO` A/B/C), and the points' bounding box, so far-away units are never held in memory |
| `map_layers/geojson.rb` | GeoJSON reader (Polygon, MultiPolygon, GeometryCollection) |
| `map_layers/point_index.rb` | Indexes the points (in the layer's coordinates) in a grid, so each unit is tested only against the points near it, as it is read, and then let go: a layer is never held whole. Replaced `locator.rb`, which indexed the units, in 0.4.0 |
| `map_layers/projection.rb` | A layer's coordinate system from a `.prj`: longitude/latitude, or Transverse Mercator (UTM) by the Krüger series (Karney 2011), checked against PROJ to well under a millimetre. WGS 84 and ETRS89 are taken as the same; other datums and projections raise `Unsupported` |
| `map_layers/shapefile.rb` | Reads a shapefile's polygons record by record: each record's 44-byte header first, the rest only when its box is near the points. Attributes with the `dbf` gem, in an encoding chosen explicitly (`.cpg`, else the code page byte, else strict UTF-8, else Windows-1252) |
| `map_layers/unzip.rb` | Zip members, read with the `rubyzip` gem (it replaced our hand-written reader on 2026-12-24). Ours: finding a member by the end of its path, and a CRC-32 check while copying, which rubyzip does not do |
| `map_layers/fetcher.rb` | Brings publishers' files to a disk cache: streamed download, size cap, reuse for 24 h, then a cheap "changed since?" check; falls back to the cached copy (flagged `stale`) when the publisher is down; extracts zip members once. Its `Download` record (URL, retrieved, Last-Modified, ETag) is what the nanopub will cite |
| `map_layers/raster.rb` | Raster layers (grids), read with our `geotiff` gem (0.5.0): from a WCS (below), or a GeoTIFF on the publisher's server read in parts with HTTP Range requests (the whole file is downloaded to the cache when the server refuses ranges). Points are put into the grid's system (`Projection.from_epsg`) and each reads its cell; the gem's errors become ours, so a publisher failing mid-read is reported like any other |
| `map_layers/wcs_coverage.rb` | Asks an OGC WCS 2.0 for the points' area only: DescribeCoverage (system, axis names, extent, cell size), then GetCoverage of the points' box plus a cell, as GeoTIFF. Subsets use the coverage's own axis names, so axis order cannot go wrong. Refuses windows over 25 million cells |
| `map_layers/wcs_description.rb` | Reads a WCS DescribeCoverage answer: coordinate system, axis names, extent, cell size (moved out of `wcs_coverage.rb` in 0.6.0). `wcs_coverage.rb` can also ask for a coverage in longitude/latitude, reprojected and resampled by the service, when the record says EPSG:4326/4258 and the coverage is kept in another system (SoilGrids' Homolosine) |
| `elc/` | The `elc_map` tool (0.6.0): an ecogeographic land characterization map, made as CAPFITOGEN3's ELCmapas does by default. `elc_map_tool.rb` (the tool), `map_maker.rb` (the steps, in order), `area.rb` (the area's units and a scanline mask of their cells), `grid.rb` (a grid lined up with CHELSA's), `grid_reader.rb` (a raster layer read at every cell centre, band by band), `variables.rb` (CAPFITOGEN's default variables and the layers they come from), `terrain.rb` (slope by Horn's method), `clustering.rb` (standardise, PCA to 75%, k-means for k = 2..8, BIC, goodfit) and `kmeans.rb` (ours, on numo: k-means++ starts, Lloyd's iterations, fitted on a 50,000-cell sample), `categories.rb` (the combinations of clusters, numbered, and the legend), `publication.rb` (the answer, and the saved GeoTIFF, legend CSV, JSON and nanopub), `saved_map.rb` (a saved map as a layer for `assign_units`, by its key), `jobs.rb` (one map at a time in the background; a call waits at most 50 s) |
| `maps/` | Map pages (0.7.0): `/mcp/maps/<key>` for a saved `unit_coverage`, `assign_units` or `elc_map` result. `routes.rb` (the page, `data.json`, `units.png`, `field.gpx`/`.kml`, the static files; a small cache per key, since saved results never change), `link.rb` (`files.map` in the three tools' answers; needs `PUBLIC_URL`), `map_data.rb` (what the page draws), `saved_points.rb` (an `assign_units` result's points with the details of the set they came from), `step_files.rb` (every file of every step, for the page's list), `elc_view.rb` and `window.rb` (which part of an ELC grid to draw, in Web Mercator rows), `unit_image.rb` (the PNG whose pixels carry category numbers), `study_area.rb` (the GADM areas the occurrences were searched in, from GADM's GeoJSON as the catalogue lists it, simplified), `field_export.rb` (GPX and KML waypoints), `lookup.rb` (0.8.0: `GET /mcp/maps?key=<key>` answers with the page's address as JSON, the endpoint of the map pages' DCAT record, for the VP), `openapi.rb` (its OpenAPI document, `map_page.json`). `assets/`: `map.html`, `map.js`, `map.css` and Leaflet 1.9.4 (vendored, with its licence and npm checksum in `SOURCE.md`) |
| `spec/maps/maps_spec.rb` | Map pages end to end on an in-memory LDP, the ELC picture from a small GeoTIFF, the window's Mercator rows, outline simplification |
| `elc/parity/` | The check of our clustering against adegenet's `find.clusters` (R), with its results: same k in all three components, adjusted Rand index 0.95-0.99. Run by hand; left out of the image |
| `gems/geotiff/` | Our pure-Ruby GeoTIFF reader and (from 0.2.0) writer, published on RubyGems as `geotiff` (MIT); the MCP installs it from RubyGems, so this folder is left out of the image. Its specs compare every cell of 14 kinds of GeoTIFF with rasterio. Releases: see its CHANGELOG |
| `map_layers/layer.rb` | `Layer` and `Distribution`, built from DCAT records. A distribution works out its kind (`:wfs`, `:wms`, `:wcs`, `:shapefile`, `:geojson`, `:geotiff`, zipped or not) from standard DCAT terms: the access service's OGC service type, or the IANA media type. A layer published in pieces is a parent with `parts` (a DCAT 3 dataset series: members say `dcat:inSeries`, or the parent says `dct:hasPart`). A grid layer says what its cells are (`gnl:cellValue`): `gnl:Measurement` (a value per point, e.g. rainfall) or `gnl:Category` (units) |
| `map_layers/catalog.rb`, `map_layers/catalog_queries.rb` | Finds layers in the FDP Index with three SPARQL queries (layers; their distributions; which layers are parts of another), one row per value, regrouped in Ruby. Filters by area covered, words and INSPIRE theme, and lists a parent instead of its parts. Cached 10 minutes |
| `../vocab/map-layers.ttl` | Our small vocabulary (`gnl:`), only for what DCAT lacks: `MapLayer`, `unitKind`, `unitAttribute`, `labelAttribute`, `filterAttribute`/`filterValue`, `packagedFile`, `featureType`, `alternativeLayer` (0.3.0), `cellValue` with `Category`/`Measurement`, and `coverage` (0.5.0) |
| `spec/fixtures/map_layers/published_catalog.ttl` | A test copy of the published layer records (`fdp/catalogs/catalog.ttl` of `Germplasm-NET/germplasm-net-map-layers`), so the specs run offline against exactly what is published. Refresh it when the records change. In that repository the vegetation parent is a `dcat:DatasetSeries` listed with `dcat:resource`, because the template's shapes require a distribution on every `dcat:Dataset`; every distribution has the template's access method and a "How to get it:" recipe |
| `spec/map_layers/catalog_spec.rb` | Runs the catalogue's real queries against the draft records with an in-memory SPARQL engine (the `sparql` gem, test-only) |
| `map_layers/wfs.rb` | Asks a WFS for the units in the points' box only. Uses WFS 1.0.0 (always longitude first) and swaps coordinates back, with a note, if a server answers latitude first anyway |
| `map_layers/reader.rb` | Reads one distribution near the points, whatever its kind; returns its units as one part per file (each with its own coordinate system: Natura 2000's zip holds a UTM zone 30 and a zone 28 shapefile), every download used, and notes. Kinds not supported yet raise `Unsupported` (`map_layers/unsupported.rb`) |
| `map_layers/assignment.rb` | The worker behind `assign_units`: tries the layer's distributions in order (WFS or WCS, shapefile or GeoTIFF, GeoJSON) until one can be read, and places every point in every unit containing it; on a grid, gives each point its cell (a unit for a category, a `value` for a measurement, with min/quartiles/max/mean in the summary). For a parent, does each part that covers the points and merges the units |
| `map_layers/publication.rb` | Saves a result in the LDP: CSV (one row per point and unit), JSON answer, and a nanopub whose provenance names the exact copy of the publisher's map used (address, retrieved, Last-Modified, ETag, stale or not), the distribution it is a copy of, and the layer's (or part's) licence and publisher |
| `map_layers/map_layers_tool.rb`, `map_layers/assign_units.rb` | The two MCP tools: `map_layers` (list layers covering an area, by words or INSPIRE theme) and `assign_units` (a layer + a saved point set's key, up to 50,000 points, or up to 5,000 points written out). When no source of a layer can be read, `Assignment.run_with_alternatives` tries its `gnl:alternativeLayer`s (GADM's provinces and municipalities have geoBoundaries') |
| `map_layers/point_set.rb` | Reads a saved set of points by key: any saved CSV with coordinates (`decimal_latitude`/`decimal_longitude` first, as `species_location` saves them; else `latitude`/`longitude`) |
| `map_layers/unit_coverage.rb` | The gap-analysis comparison: two `assign_units` keys made with the same layer; coverage as the notebook defines it, gaps with the centre of their occurrences, covered and bank-only units; lists capped at 50, everything saved |
| `gbif/occurrence_points.rb` | GBIF occurrences of a species in areas (country code, GADM id, or a place name resolved by GBIF's GADM search), fetched four pages at a time, up to 20,000; saved, never returned |
| `core/saved_result.rb` | The shared saver of the new tools (CSV, JSON, nanopub under one key) and `SavedResult.load(key)`, which reads a result back from this server's own LDP folder only. The older savers could move onto it |
| `spec/map_layers/gap_analysis_spec.rb`, `spec/gbif/occurrence_points_spec.rb` | The key chain end to end with an in-memory LDP: points by key, the geoBoundaries fallback, coverage counts, the nanopubs' links; GBIF paging, capping, area names |
| `spec/map_layers/tools_spec.rb` | Both tools end to end through the MCP handler: GADM GeoJSON (after the shapefile is skipped), the IEPNB WFS (normal, latitude-first, down), saving and the nanopub |
| `core/http_download.rb` | The streaming, conditional, redirect-following download behind the fetcher |
| `core/query_arguments.rb`, `core/tool_routes.rb` | Every tool as a plain web service at `/mcp/tools/<name>`: query parameters typed by the tool's schema, and the route helpers |
| `core/snapshot_cache.rb` | Dated snapshots for tools that save files; repeats within the tool's window (24 hours by default) reuse the snapshot. Kept in memory and (0.8.2) in `snapshot-index.json` on the cache volume, read back after a restart less what is past its window; `core/snapshot_file.rb` reads and writes the file |
| `core/tool_openapi.rb`, `bin/write_tool_openapi.rb` | One OpenAPI document per tool, for the tools' DCAT records in `Germplasm-NET/germplasm-net-tools` |
| `core/sparql.rb`, `core/germplasm_index.rb` | SPARQL SELECT for any endpoint, and our FDP Index's settings. Moved out of `flair_gg/` so that map layers do not depend on FLAIR-GG code |
| `spec/map_layers/engine_spec.rb` | Specs for the above |
| `spec/fixtures/map_layers/` | The tiny test layer (`make_fixtures.py` writes it: a square with a hole, a two-island unit, an overlapping square), and `halves.ttl`: test-only records of a parent layer with three parts |

Outside this folder:

| Path | What it is |
|---|---|
| `../examples-of-use/gap-analysis/gap_analysis_Papaver_rhoeas.ipynb` | The copy of Alberto's notebook (plain Jupyter). His replaced cells stay as raw cells marked `ORIGINAL`; its first cell has a progress table. New: `species_location` for the germplasm points (sections 3-5), map files downloaded from their publishers (6b), provinces by `map_layers` + `assign_units` compared with his result (14.2b), and the citations read from the saved nanopubs (17) |

## Gems

Scanned on RubyGems on 2026-12-24, before writing more format code:

| Gem | Decision |
|---|---|
| `rubyzip` 3.9 (pure Ruby, maintained, no dependencies) | **In use** (`map_layers/unzip.rb`), in place of our own zip reader. It does not check members' CRC-32, so we do |
| `dbf` 5.6 (pure Ruby, maintained; needs Ruby 3.3) | **In use** (0.4.0) for the shapefiles' attribute tables, read by record number. We pass the encoding ourselves: left alone, it falls back to the system's and replaces bytes it cannot decode without saying so |
| `rgeo` 3.1, `rgeo-shapefile` 3.1, `rgeo-geojson` 2.2 (maintained; the GEOS C library is optional) | **Not used** (decided 2026-12-25, slice 1b). `rgeo-shapefile` builds every record's full geometry before anything can be looked at, so it cannot skip far-away records by their bounding box, and Natura 2000's shapefile is 193 MB; it would also bring in `rgeo`. Reading polygons from a `.shp` takes about 50 lines, so `shapefile.rb` does that and uses `dbf` for the attributes |
| `proj4rb`, `rgeo-proj4` | Not used: they need the native PROJ library (more to scan and patch). No pure-Ruby projection gem was found, so projecting points is hand-written (`projection.rb`, 0.4.0) |
| `georuby` | Not used: last released in 2015 |
| `pura-tiff` | Not used (checked 2026-12-25): 8-bit images only, no Deflate and no tiles, so it cannot read elevation, climate or rainfall grids |
| `geoloader` 0.1.0 | Not used (checked 2026-12-25, at Mark's suggestion): it loads GeoTIFFs and shapefiles into GeoServer, GeoNetwork and Solr, and has no way to read a cell's value. Last released in 2014; it pins old `rubyzip` (~> 1.1), `jekyll`, `resque` and `rest-client` |
| `numo-narray-alt` 0.12 (C extension, no system libraries; maintained fork of `numo-narray`) | **In use** (0.6.0) for the ELC map's arrays: 760,000 cells by up to 4 variables, which plain Ruby arrays make too slow and too big. Compiled in the image's build stage, which already has `build-essential` |
| `rumale-decomposition` 2.3 (pure Ruby, on numo) | **In use** (0.6.0): PCA for the ELC clustering. Mark's choice of rumale for the statistics |
| `rumale-clustering` 2.3 | **Not used**: its k-means took 203 s and 524 MB for a single 8-cluster fit on 700,000 cells, and goodfit needs 70 fits. `elc/kmeans.rb` is our own, on numo (k-means++, scikit-learn's stopping rule, fitted on a 50,000-cell sample): all 70 fits for one component in about 40 s |
| `chunky_png` 1.4 (pure Ruby, MIT, no dependencies; last released 2020, stable and very widely used) | **In use** (0.7.0) to write the map pages' ELC picture. Writing a PNG with Zlib is short, but a well-used gem was there (Mark: reuse first) |
| `geotiff` 0.2.1 (ours) | **In use** (0.5.0; 0.2.0 adds the writer, for the ELC maps; 0.2.1 asks for `identity` on range requests). No pure-Ruby gem reads GeoTIFF cell values (the others need GDAL, a native library to scan and patch), so we wrote one and published it for everyone: strips and tiles, none/LZW/Deflate, both predictors, integer and float cells, BigTIFF, nodata, scale and offset, and HTTP Range reading |

## How to run the tests

Ruby 3.3 or later (the `dbf` gem; the image uses 3.4; on the development machine, rvm's Ruby 3.4.13, the
default since 2026-12-26: a terminal opened before that still has 3.2.4). From this folder:

```
bundle install
bundle exec rspec      # all specs; they never reach the network (WebMock)
bundle exec rubocop
```

With an older Ruby, run them in the image's Ruby on a FRESH copy of the tracked files (so `.env` stays out;
a reused copy keeps files since deleted, and specs of deleted code then still pass: found 2026-12-26):
`docker run --rm -v "$PWD/copy:/app" -w /app ruby:3.4-slim bash -c "apt-get update && apt-get install -y
build-essential && bundle install && bundle exec rspec"`.

## Research findings (2026-12-24)

The publisher's own sources for the notebook's layers:

| Layer | Publisher, licence | What is offered | Notes |
|---|---|---|---|
| Provinces, municipalities | GADM 4.1; free for academic and non-commercial use, **no redistribution** | GeoJSON per level (`gadm41_ESP_2.json` 0.8 MB, `gadm41_ESP_4.json.zip` 1.7 MB); shapefile zip (12 MB) | Pulled at run time, not re-hosted. GADM's **JSON drops the spaces** in names ("CiudadReal", "PalmadeMallorca"); the shapefiles keep them, so prefer the shapefile (as the notebook does). No DCAT record exists: ours will be the description |
| Natura 2000 | MITECO, CC BY | DCAT record on datos.gob.es (`e05068001-espacios-protegidos-de-la-red-natura-2000`) with distributions: `rn2000-shp.zip` (118 MB, the notebook's file), `rn2000-geojson.zip` (163 MB), GML, KMZ; also a High Value Data API | Big files: read the shapefile record by record (slice 1b) |
| Potential vegetation series | MITECO Banco de Datos de la Naturaleza | `series_p_tcm30-199924.zip` (7.6 MB, Peninsula and Balearics), `series_c_tcm30-199925.zip` (0.4 MB, Canaries), KMZ | No DCAT record found anywhere: ours will be the description |
| Mean annual precipitation | MITECO (water), CC BY 4.0 | DCAT record in MITECO's catalogue; a WMS (`gis.miteco.gob.es/geoserver/agua/rechid_precipitacion/wms`) and a raster zip | A WMS `GetFeatureInfo` returns the value at a point, so no download is needed (slice 1c) |
| Provenance regions | IEPNB (MITECO) | WFS `geoserver.iepnb.es/geoserver/recursos_geneticos/wfs`, type `recursos_geneticos:region_procedencia` (the notebook's source) | **Moved**: geoserver.iepnb.es has answered HTTP 503 ("no healthy upstream") since 2026-12-24; the same WFS answers on `iepnb.gob.es/geoserver/recursos_geneticos/wfs` (record updated 2026-12-25). MITECO's web pages offer only PDFs, so there is no file to fall back on yet |

Other gotchas found:

- **Read the saved CSV and TriG as UTF-8.** A server that sends `text/csv` without a charset makes Python's
  `requests` decode it as Latin-1 ("LeÃ³n" for "León"): 117 of 1,629 points "differed" until the notebook
  decoded the bytes as UTF-8 itself. (To check: which Content-Type the LDP sends back.)

- **datos.gob.es** has a working DCAT SPARQL endpoint (`https://datos.gob.es/virtuoso/sparql`) and is a
  good place to find government records to wrap.
- **Turtle escapes:** write media types as full IRIs. A prefixed name like `media:application\/zip` needs
  backslash escapes, and Ruby's rdf-turtle 3.3 keeps the backslashes in the IRI (rdflib removes them).
- **MITECO's own catalogue** (`catalogo.datosabiertos.miteco.gob.es`, CKAN) does not send its intermediate
  TLS certificate, so strict clients (Ruby, curl) refuse it. Its download host `www.miteco.gob.es` is fine.
  At run time our tools only read our own Lean FDP and the download hosts, so this does not affect them.

First measurements of the engine on real GADM files (a laptop, Ruby 3.2): provinces, 52 units, read in
0.03 s, +5 MB memory; municipalities, 8,302 units, read in 0.26 s, +51 MB; 10,000 point lookups in about
0.2 to 1 s. Known points (Puerta del Sol, Albacete, Palma, Burgos, a point at sea) all land correctly.

## State

- 2026-12-26 (later): the 2012 ELC map of Spain is out of reach: Elena Torres can neither obtain its file nor
  reproduce it, so `elc_map` stays our way to an ELC map (TODO.md). Her questions on `elc_map` remain open.
- 2026-12-26 (0.8.2, released: tag `mcp-v0.8.2`; **deployed** and checked: after Mark restarted the container,
  a repeat of `occurrence_points` Eruca vesicaria, Albacete returned the snapshot made before it, key
  ec40de1e-4c3a-4d0d-a518-8fdc6cf99359, marked reused): the snapshot index survives restarts
  (`snapshot-index.json` on the cache volume, the one that keeps the map layers; no compose change). Elena
  Torres's first feedback on the ELC step is in TODO.md, as questions for her.
- 2026-12-26 (0.8.1, released: tag `mcp-v0.8.1`; **deployed** and checked: the bare GET answers live in 0.2 s,
  and a fresh harvest of germplasm-net-tools is "accepted" with no warnings, elc_map included): a GET of `/mcp/tools/elc_map` with no query
  string (the FDP Index's liveness check) answers "no_parameters" at once instead of making the default map
  (`Mcp::Tool.bare_get`).
- 2026-12-26 (0.8.0, released: tag `mcp-v0.8.0`, image `markw/germplasm-net-mcp:0.8.0`; **deployed** and checked:
  the lookup answers live; the index accepted the `map_page` record; the VP lists `Map_page`, its form
  pre-fills the example key, and running it shows the page's address, or a bad key's error under "Sources
  that failed"): the map pages are a data service of their own.
  `GET /mcp/maps?key=<key>` answers with the page's address as JSON. Its DCAT record (`map_page`, type
  `flair:Map_page`, a new class under EDAM "Visualisation") goes in Germplasm-NET/germplasm-net-tools with
  `map_page.json`, so the VP lists it. Mark's decisions are in the CHANGELOG. Also checked: the Skill in Hermes
  gave the right numbers for Papaver rhoeas by province (key fc21d155), different from Claude Web's run the day
  before only because that one used the ELC map (same 2,727 occurrences and 5 accessions).
- 2026-12-26 (later): the gap-analysis Skill also runs in Hermes (`~/.hermes/skills/`, the same SKILL.md
  format). Hermes shows only the first 60 characters of a skill's description by default
  (`skills.index_desc_limit`), so the description now starts with when to use it: "Gap analysis: where a
  plant grows wild but no bank holds it." Hermes's SOUL.md points to the skill for gap analyses.
- 2026-12-26: VP 0.4.15 (no MCP code) is deployed, and its old MCP and chart addresses redirect here (checked
  live: 308 and 301, POST included). The FLAIR-GG website's "AI & MCP" section now describes this server and
  all 11 tools (FLAIR-GG `index.html`).
- 2026-12-25 (after 0.7.0): **0.7.0 is deployed** and was checked end to end from Claude.ai (Mark: the map page
  rendered). **This server is now the only home of the MCP tools:** the FLAIR-GG VP has none left from its 0.4.15
  (released and deployed 2026-12-26). The VP's old addresses only redirect here:
  `/flair-gg-vp-server/mcp` goes to `/mcp`, and `/flair-gg-vp-server/charts/...` to `/charts/...`.
  **Field use of the map pages: decision deferred by Mark.** The questions for the biologists are in TODO.md
  ("Map pages in the field"). Today the page needs internet, and the GPX/KML hold points, not units.
- 2026-12-25 (0.7.0, released: tag `mcp-v0.7.0`, image `markw/germplasm-net-mcp:0.7.0`; deployed): **map pages** for the biologists who choose where to
  collect (Mark: access past local laws and private or public land decides it, so they must see the gaps and
  zoom in; the information matters, not the notebook's style; units with points matter most; desk first, the
  field later; choices are recorded on paper). `files.map` in `unit_coverage`, `assign_units` and `elc_map`
  links `/mcp/maps/<key>`: status-coloured units, points, numbered gaps, the GADM search area outlined with
  the rest faded, IGN maps and aerial photos or OpenStreetMap, cell and point popups with directions links,
  every step's files, GPX/KML waypoints. Checked on a local server reading the live LDP with the keys of
  Mark's Claude.ai analysis, in headless Chromium at desktop and phone sizes (no console errors). Not done:
  the outlines of outline layers (provinces, Natura 2000), barrier layers (Catastro, protected areas) until
  the biologists say which, offline use (`TODO.md`).
- 2026-12-25 (0.6.1 live): measured what one gap analysis by ELC category costs in tokens, for Mark. Each
  tool call is a model turn that re-sends all before it: about 17,000 tokens are fixed per turn (11 tool
  definitions about 11,200, the Skill about 2,400, server instructions about 450, plus the client's system
  prompt), and the answers add 450 (occurrence_points), 800 (species_location), 200 per "running",
  6,600 (elc_map "done", the largest), 1,500 and 730 (assign_units) and 2,500 (unit_coverage). In all:
  about 165,000 input tokens over 7 turns with a reused map, 206,000 over 9 with a fresh one, about 31,000
  of them new (the rest are prompt-cache reads), and 2,400-2,700 output tokens. Measuring found that the
  snapshot index does not survive a restart (`TODO.md`, "Keep the snapshot index across restarts").
- 2026-12-25 (0.6.1 live; checked): `assign_units` reads the live ELC map of Spain by its key (2 s; Toledo,
  Mulhacén, Mallorca in categories 135, 84, 34, as rasterio reads it). The whole gap analysis by ELC category
  ran on the live server for Papaver rhoeas in Madrid and Castilla-La Mancha: 2,727 GBIF occurrences in 55
  categories, 5 accessions in 4; 3 categories covered (5.5%), 52 gaps (the largest: 251 occurrences, centred
  at 40.74, -3.675); unit_coverage's answer 8,094 characters. 345 occurrences (12.7%) fell in no category,
  mostly in cities (SoilGrids maps no soil there): a question for Elena in `TODO.md`.
- 2026-12-25 (0.6.1, released: tag `mcp-v0.6.1`): 0.6.0 went live and its check found that `assign_units`
  could not read an ELC map by key from the live LDP. Net::HTTP asks for gzip by default, and the LDP then
  applies a byte range to the compressed stream; range requests now ask for `identity` (fixed in `geotiff`
  0.2.1 too, published by Mark and required by 0.6.1). Checked against the live map (key
  2168fdc6-b7d9-4684-ba6d-d6cdbdfade4f, made on vps80 in 3 min 40 s, identical cell for cell to the local
  run): Toledo, Mulhacén, Mallorca in categories 135, 84, 34, as rasterio reads it. Also: `Catalog.find`
  reloads for an unknown layer at most once a minute (0.6.0's new layers stayed invisible for 10 minutes
  after the index had them), and `elc_map` tells a model to call again straight away while a map is
  "running" or "busy" (each call already waits up to 50 s), as the Skill now does. Prompted by Mark's
  question whether the Skill should warn about the timeouts and caching.
- 2026-12-25 (0.6.0, released: tag `mcp-v0.6.0`, image `markw/germplasm-net-mcp:0.6.0`; `geotiff` 0.2.0,
  with the writer, published on RubyGems by Mark): **`elc_map`**, an ecogeographic land
  characterization map, made as CAPFITOGEN3's ELCmapas does by default, from CHELSA (climate), SoilGrids
  (soil) and IGN (elevation), read from the publishers at run time. Its saved GeoTIFF's key works as a layer
  in `assign_units`, so `unit_coverage` compares occurrences and accessions by ELC category. Live, with the
  defaults (the Peninsula and the Balearics at 30"): 146 s, peak 448 MB, 6/6/6 clusters, 170 categories.
  Checked against adegenet on all 761,741 cells: the same k in each component, adjusted Rand index
  0.95-0.99 (`elc/parity/`). Maps run in the background, one at a time; a call waits at most 50 s
  (Cloudflare cuts at 100 s) and otherwise answers "running". Mark's calls: rumale for the statistics,
  CAPFITOGEN's default variables until Elena's view, the map as a file and a layer, the Peninsula and the
  Balearics by default, and Ruby with an R check rather than R or Python in the image. Open questions for
  Elena: in `TODO.md`. 390 specs; rubocop clean. Image smoke test (no secrets, a throwaway stand-in LDP):
  "running" then "done", the four files saved, `assign_units` by the key agreeing with rasterio on the saved
  GeoTIFF. Points in city centres get no category (SoilGrids maps no soil under cities), as in CAPFITOGEN.
- 2026-12-25 (0.5.0 live; checked: 10 tools, `map_layers` 8 of 8 usable, precipitation "a value per point").
  On the live server, precipitation for the 9,110 GBIF points saved by `occurrence_points` gave the same values as
  the local rasterio check (9,071 with a value), in 3.9 s; the 5 FLAIR-GG accessions 293-881 mm, one with none
  (Menorca's north coast: MITECO's cell is empty there, as rasterio reads too). The saved CSV has the value column,
  the nanopub the grid method, the GetCoverage address and CC BY 4.0; `unit_coverage` refuses the keys, saying
  why. The notebook copy ran top to bottom against the live server (28 of 28 code cells) without Alberto's grid
  file: 14.2c filled `mean_precip_mm` and the section 16 figures drew from it. Two matplotlib fixes in the copy:
  `boxplot(tick_labels=)` and `plt.get_cmap` (matplotlib 3.11, which the unpinned `%pip` cell installs, removed
  `labels=` and `cm.get_cmap`; his original has the same two problems).
- 2026-12-25 (0.5.0, built): **slice 1c, rasters.** `assign_units` reads grids with our
  `geotiff` gem: through a WCS (`wcs_coverage.rb`) or a GeoTIFF read in byte ranges (`raster.rb`). Precipitation
  (MITECO's WCS, recorded in germplasm-net-map-layers commit b2c64ba) is usable, so `map_layers` lists 8 of 8 usable;
  measurement layers give each point a `value`, and `unit_coverage` refuses them. Checked on MITECO's live WCS:
  9,110 GBIF points, every value equal to rasterio's on the same GetCoverage answer (9,071 with a value, 39
  without), in 1.4 s. 355 specs; rubocop clean. Mark asked for the reader to become a gem (published on
  RubyGems by him, 0.1.0) and then to be wired in; he also had us check the `geoloader` gem first (not usable,
  see Gems). Next: the ELC map tool (`elc_map`), which builds on this reader.
- 2026-12-25: Mark turned off Cloudflare's Browser Integrity Check for the whole linkeddata.systems zone. It
  refused Python's built-in `urllib` (error 1010, for its `Python-urllib` User-Agent), so `urlopen` or
  `pandas.read_csv(url)` could not reach the MCP, the VP or the LDP. Checked: plain `urllib` now reaches both MCP
  servers (10 and 6 tools), the VP, the LDP and the germplasm index.
- 2026-12-25 (0.4.0, live the same day; checked: 10 tools, `map_layers` 7 of 8 usable; the notebook's chain on
  every GBIF record gave provinces 21.1% from GADM itself (0.3.0 had fallen back to geoBoundaries, 20.0%),
  municipalities 0.3%, vegetation 7.5%, Natura 2000 0.9%, provenance 16.7%, as in the local check; saved CSV
  and nanopub readable, the nanopub cites the MITECO shapefile): **slice 1b, shapefiles.** `shapefile.rb` (record by
  record, far records skipped by their box), `projection.rb` (UTM by the Krüger series), `point_index.rb`
  (points indexed, units streamed) and `Geometry::EdgeStrips`. `rgeo-shapefile` was not used (see Gems).
  Checked on the publishers' files against geopandas: GADM levels 2 and 4, the vegetation series (both
  parts) and Natura 2000 (both files, TIPO A/B/C), 9,110 GBIF points and 5 accessions each: every point
  got the same units. Coverage on every GBIF record of the five communities: provinces 21.1% (4 of 19, as
  in the notebook), municipalities 0.3% (4 of 1,501), vegetation series 7.5% (5 of 67; the notebook's
  sample gave 11.4%), Natura 2000 sites 0.9% (2 of 230). Times and peak memory for 9,110 points (Ruby
  3.4): provinces 0.2 s, municipalities 0.8 s, vegetation 0.8 s, Natura 2000 4.4 s and 91 MB.
  Image smoke test (no secrets): 10 tools, `map_layers` 7 of 8 usable (precipitation, WMS, waits for 1c);
  `assign_units` on the real MITECO files placed points in the vegetation series (both parts, 2 s) and
  Natura 2000 (overlapping Teide sites both given; 56 s, mostly the first 118 MB download).
- 2026-12-25 (0.3.1, live with VP 0.4.14 the same day; checked: no workaround wording on either server,
  `map_layers` 5 of 8 usable; OpenAPI documents published): two fixes prompted by Claude on claude.ai. (1) The
  reference-notebook hint of `species_location` and `iucn_endangerment_status` told an agent whose fetch tool
  is restricted to look for another tool with broader network access; it now says reading the notebook is
  optional and to present the data plainly otherwise (also removed from the VP's copies). (2) `map_layers`
  marks each layer `usable` (with `not_usable_because` when false) and lists the usable ones first: Natura
  2000 and the vegetation series (shapefiles) and precipitation (WMS) looked usable until `assign_units`
  refused them. Slice 1b (shapefiles) and 1c (rasters) will turn them usable without any other change.
- 2026-12-25 (0.3.0 live): the whole chain ran against `https://vp.linkeddata.systems/mcp` with Alberto's five
  communities: `occurrence_points` 9,110 points (17 s); `species_location` 5 accessions; coverage by province
  20.0% (4 of 20), municipality 0.3% (4 of 1,501), provenance region 16.7% (5 of 30); the largest answer
  7,797 characters. GADM's file server answered on and off: the province call fell back to geoBoundaries
  (the nanopub names geoBoundaries, the INE licence and the file used), the municipality call used GADM.
  `collection_timing` at the first gap's centre (Sistema Ibérico Meridional, 2,181 occurrences): flowering
  Apr-May. The tool records (germplasm-net-tools) and the geoBoundaries layers are registered in the index.
- 2026-12-25 (0.3.0, live on vps80 the same day): **slice 2, the end-to-end gap analysis**, built before
  slice 1b (shapefiles) at Mark's choice, after he asked whether an accurate gap analysis could be done from
  a chat window at all when answers are shortened. The answer is keys: `occurrence_points` (new),
  `species_location` → `assign_units` (`points_key`, new) → `unit_coverage` (new), with the Skill in
  `../skills/gap-analysis/SKILL.md`, and two new rules in the server's instructions (never compute from a
  shortened answer's rows; pass keys, never copied points). Run locally against the real banks, GBIF and
  IEPNB, with a stand-in LDP: Papaver rhoeas in Alberto's five communities, 9,110 GBIF points (24 s), 5
  accessions; provenance regions: 30 with occurrences, 5 covered, **16.7%** (checked independently from the
  saved CSVs with pandas). Alberto's notebook reports 14.3% for provenance regions, from at most 500 GBIF
  records per community (2,500 at most): the difference is the sample, not the method; the notebook copy
  now has a cell that runs the tools on his own GBIF points, for a like-for-like comparison. The first gap's
  centre went straight into `collection_timing` (flowering April to May, peak May). geoBoundaries' provinces
  and municipalities were added as GADM's alternatives (`gnl:alternativeLayer`), after checking them: on
  the 9,110 points, its provinces agree with GBIF's own GADM provinces for 99.89% of points (the 10 others
  lie on borders, with coordinates to about 1 km); its simplified municipalities agree with its full ones
  for 99.36%. Reading them takes about 150 MB and 100 MB at peak. New records: the two layers (map-layers
  FDP), the two tools (tools FDP; classes `MCP_occurrence_points` and `MCP_unit_coverage` in the FLAIR-GG
  Application Ontology).
- 2026-12-25 (0.2.6, deployed by Mark the same day; checked live: iucn 35,616 characters, shortened, its saved
  CSV complete with 447 rows and the same counts; Narcissus 86 records, saved): answer sizes, as Mark decided: under about 12,000 tokens
  each (his figure, from about $4 per million input tokens: at most about $0.05 an answer), documented in
  the README. `core/answer_budget.rb` holds the limit; `flair_gg/bank_answer.rb` and `flair_gg/publication.rb`
  make species_location and iucn_endangerment_status save their complete results (CSV, JSON, nanopub) and
  shorten their answers; keyword_search and sparql_query cap their lists; assign_units caps its units. Their
  answer shapes changed (see CHANGELOG); the gap-analysis notebook copy reads species_location's new shape
  and takes the rows from the saved CSV. Run against the real banks locally: Narcissus ~6,700 tokens (86
  records, not shortened); iucn ~12,000 tokens, 189 of 447 rows left out, counts complete (CR 97, EN 122,
  VU 228). Also a 10 s open timeout, so a dead publisher costs seconds, not 2 minutes. GADM's file server
  (geodata.ucdavis.edu) has not completed a TLS handshake since the morning of 2026-12-25; GADM names no
  other host, and copies elsewhere are redistributions its licence does not allow. An openly licensed
  alternative layer (geoBoundaries, CC BY 4.0) is an option for Mark.
- 2026-12-25 (after 0.2.5 went live): GADM's file server (geodata.ucdavis.edu) stopped answering, and live
  `assign_units` on GADM provinces failed with the new wording ("The file server geodata.ucdavis.edu, run by
  GADM, is not answering..."). It should have used its copy (fetched at 04:05 that day, so not even due for a
  recheck), so the live cache volume seems to have come up empty after the deploy. Cause: vps80's compose file is
  kept by hand (no git checkout there) and never got the volume lines from 0.2.0; Mark added them, and a copy
  now survives a forced recreate of the container. A local
  run of the 0.2.5 image on a cached copy, with GADM down, used the copy and said so: the code works. That
  run also took 2 minutes, because a connection that never opens waits the fetcher's whole 120 s timeout
  (see TODO.md). Token use: Mark asked that big data never reach the LLM; answer sizes measured, see TODO.md.
- 2026-12-25 (0.2.5 and VP 0.4.13 live): deployed by Mark; OpenAPI documents (503) published. Checked live:
  a failing tool (wfo_name_match, WFO's Cloudflare) answers 503 with its message through Cloudflare, and the
  VP results page lists it under "Sources that failed" (before: a 500 page); the footer reads 2023–2027.
- 2026-12-25 (0.2.5 and VP 0.4.13, released): handling a publisher that is down, as Mark
  decided. (1) A failed source answers 503: Cloudflare replaced our 502 with its own page. But the VP
  showed no service error at all: any non-2xx answer made its whole run a 500 page, losing the other
  providers' results too, so VP 0.4.13 catches failures per provider and lists them on the results page
  with the service's own message. (2) `assign_units` names the publisher and its server and says the fault
  is there. (3) GETs retry briefly (1 s, then 2 s) on 502/503/504 or a failed connection; not timeouts.
  (4) The search for a second distribution of the provenance regions found that IEPNB's WFS had moved
  to iepnb.gob.es; the record was fixed and re-registered, and the live 0.2.4 places points again
  (Madrid in "28.Campo Arañuelo-Cuenca de Madrid", Albacete in "33.La Mancha"). No file download was found;
  datos.gob.es was in maintenance. Caching publishers' data is ruled out. The fetcher's working copies
  (map_layers/fetcher.rb: each file kept on the server's disk, rechecked every 24 hours, an older copy used,
  and said so, when the publisher is down) stay as they are: Mark, 2026-12-25, "we're maintaining provenance
  and not republishing, so I think this is a reasonable way forward".
- 2026-12-25 (0.2.4 live): Mark deployed it; the layer records were then pushed and re-registered. The
  index refreshed every layer graph within about a minute (one graph per dataset): 8 layers under the new
  namespace, none under the old. Live: `map_layers` lists 6 (the vegetation parent stands for its two
  parts); `assign_units` places the form's example points in Madrid and Zaragoza. The IEPNB provenance
  regions could not be read because geoserver.iepnb.es was down (HTTP 503), but the error shows the record
  was read (its WFS feature type). That error reaches MCP clients but not the VP form (see TODO.md).
- 2026-12-25 (0.2.4, released): w3id.org PR 7657 was merged, and
  `https://w3id.org/germplasm-net/vocab/map-layers` redirects (303) to the Turtle file. The `gnl:` namespace
  is now `https://w3id.org/germplasm-net/vocab/map-layers#` everywhere: `../vocab/map-layers.ttl`,
  `map_layers/catalog_queries.rb`, the spec fixtures, and the layer records in
  Germplasm-NET/germplasm-net-map-layers (committed there, pushed only once 0.2.4 is deployed, because
  0.2.3 looks for the old namespace and 0.2.4 for the new one; then the records are re-registered with the
  index). The catalogue queries, run on the real edited records, find all 8 layers. The FLAIR-GG
  Application Ontology's w3id PR (7658) got the README with maintainer info that w3id asked for.
- 2026-12-25 (0.2.3 live): Mark deployed VP 0.4.12 and MCP 0.2.3; the germplasm-net-tools OpenAPI documents
  for 0.2.3 were then published. Checked on the live VP: every field of every tool's form starts filled
  (iucn_endangerment_status has no parameters), no JSON body box; the pre-filled collection_timing call
  (Burgos, Albacete and 50 km around Madrid), assign_units (Madrid, Zaragoza) and map_layers all answer.
- 2026-12-24 (night, 0.2.3): Mark checked the live VP form after 0.2.2 and found assign_units still showed a
  blank `points` and a generic JSON body box. What he asked for is that EVERY field of the VP form starts
  with a working example. He decided: collection_timing takes places and a circle together (the circle is
  one more area), so a form with every field filled works; and the OpenAPI documents describe only the GET,
  so the VP shows one field per argument and no JSON body box (POST still works, and the document says so in
  words). VP 0.4.12 reads a JSON-valued parameter's example from its `content`, where `points` keeps it.
  Every pre-filled form was submitted, as the VP sends it, to a local server: all work except
  `wfo_name_match` (WFO's Cloudflare blocks this machine).
- 2026-12-24 (night, 0.2.2): examples, at Mark's request ("let's be very polite to our users", as UniProt's
  SPARQL description is). Each tool declares one or more complete calls that work as given
  (`Mcp::Tool.example`); they go into its OpenAPI document only, not into MCP. The first is the main one:
  each parameter's `schema.example`, which the VP's form starts with. Every example is also listed in the
  parameter's `examples`. The VP's form sends every field, empty ones too, and a list as one value, so an
  empty value now counts as not given and a list may be one JSON array. VP 0.4.11 shows non-text examples
  (it crashed on them before) and escapes them. All example calls were run against a local server:
  all work except `wfo_name_match` (WFO's Cloudflare blocks this machine, as before).
- 2026-12-24 (night, 0.2.1): modularity first (Mark). Every tool is also a plain data service at its own
  address, `/mcp/tools/<name>`, with its own OpenAPI document, so the VP calls it by its type like any other
  service and builds one form field per argument; MCP is the way in for AI chat. Saving tools answer with a
  dated snapshot (Mark: the data change constantly, users share the output, the nanopub says when), reused
  for 24 hours (each tool can set its own window, for future streaming data) so reloads, retries and link
  previews do not fill the LDP. Base image moved to Ruby 3.4 (3.2 is end of life). Release prepared, not
  deployed.
- 2026-12-24 (night, later): the tools are now data services in their own right. Mark decided: one
  `dcat:DataService` per tool, each with its own `dcterms:type`, because the VP expects every service to be
  modular; the tool's name on the record; one OpenAPI document per function. New Lean FDP
  `Germplasm-NET/germplasm-net-tools` (from the FLAIR-GG template copy) holds the eight records; the types
  are new classes of the FLAIR-GG Application Ontology (`MCP_tool`, a child of EDAM Data retrieval, and one
  child per tool), with `mcpToolName`. That ontology's w3id address had never been created, so its IRIs
  (also used by the banks' IUCN services) return 404; https://github.com/perma-id/w3id.org/pull/7658
  fixes that. A dry run of the index's ingest accepted all ten records without warnings.
- 2026-12-24 (night): 0.2.0 deployed on vps80 by Mark and checked live (eight tools; one CORS header);
  the notebook copy, run against the live server, matched Alberto's geopandas join (GBIF 1,629/1,629,
  germplasm 5/5) and printed the citations from the saved nanopubs. Asked w3id.org for permanent vocabulary
  IRIs: https://github.com/perma-id/w3id.org/pull/7657 adds `https://w3id.org/germplasm-net/vocab/<name>`
  (303 to the Turtle file on GitHub Pages). The vocabulary is light OWL (one class, a few datatype
  properties) and will grow. The `gnl:` namespace stays as it is until that PR is merged; then it changes
  everywhere at once (see TODO.md, "Later").
- 2026-12-24 (evening): checked the registration of the layer records with the Lean FDP Index before
  registering for real (Mark: "a good test of the Lean FDP index, since this is the first time it has
  experienced something other than a traditional FDP"). A dry run of the index's own code, then FAIR
  Champion on every record, found:
  - **Index (fixed in Lean-FDP-Index, decision #28, not yet deployed):** a Lean FDP's catalog document is
    never stored, so anything said about a shared IRI in it (the areas' `dcat:bbox`, the publishers'
    names) was lost; `dcat:DatasetSeries` was not a type of its own, so the vegetation parent was lost; and
    a part's `dcat:inSeries` was turned into a backwards `dct:hasPart`.
  - **Records:** raw.githubusercontent.com serves Turtle as text/plain, so FAIR Champion could not read
    them. The base IRI is now the GitHub Pages address,
    `https://germplasm-net.github.io/germplasm-net-map-layers/fdp/`, as for the bank FDPs. The index's minimum
    requirements (a copy of ERDERA's Level 1 conditions, reused because they are good requirements; ERDERA is
    not involved) want contact point, language, theme and publisher on every record, distributions and
    services included; added.
  - **Stop-gap licences:** MITECO's records state no licence for the vegetation series and the provenance
    regions, and the IEPNB WFS was down (HTTP 503) all day. Mark agreed, for this project only, to assume
    CC BY 4.0 there (what MITECO declares for its other layers); each such record says so in a
    `skos:editorialNote`. Remove them when MITECO states its own. Mark is writing to MITECO, offering our
    help, so that their records carry what every machine user will need.
  All 21 records then passed the dry run with Champion. The spec fixture is a copy of the records at
  `0f46a8e`. Mark deployed Lean-FDP-Index 0.13.0 the same day; the records were then registered: all 21
  accepted with no warnings, and the MCP catalogue, querying the live index, found every bbox, publisher
  and licence, and the vegetation series with its two parts. Release 0.2.0 is prepared (CHANGELOG,
  VERSION, compose files, image built locally).
- 2026-12-24 (later): the notebook copy (`../examples-of-use/gap-analysis/`), run headless from top to
  section 14.2b, plus section 17, against a local server reading the draft records (the layers' Lean FDP is
  not published yet) and a local stand-in for the LDP. With Alberto's own GBIF query (1,629 points), and
  `assign_units` reading the saved CSV, every point landed in the same province as his geopandas join
  (1,629/1,629; germplasm 5/5); section 17 printed the GADM citation from each saved nanopub. Also:
  `rubyzip` in place of our zip reader; the vegetation parent record (`vegetation-series-es`), with parts
  handled by the catalogue, `assign_units` and the nanopub. Mark created
  `Germplasm-NET/germplasm-net-map-layers` from the FDP template; the layer records were brought to its
  conventions (access methods,
  "How to get it:" recipes), pass its validator, and were pushed there (`a01f9ea`). The
  draft folder here was removed. Next: the index harvests them; release 0.2.0; then slice 1b (shapefiles).
- 2026-12-24: slice 1a under way. Done: SPARQL moved to core (`a35760f`); docs on the independence of this
  repo from FLAIR-GG (`b30aa79`); the engine's geometry, GeoJSON and zip readers, grid locator (`f8bdc02`);
  the disk cache (`69d08cb`); clearer names in the locator (`a008e9f`); DCAT discovery (`catalog.rb`), the
  vocabulary and the draft layer records (`bf3484b`); the WFS reader and the `map_layers` and `assign_units`
  tools. See `git log` for later commits.
- 0.1.0 (2026-12-22) is the released, deployed server (tag `mcp-v0.1.0`). None of the map-layer work is
  deployed yet.

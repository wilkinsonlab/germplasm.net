# Changelog

All notable changes to the Germplasm.NET MCP server. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed
- **Specs of deleted code.** `spec/map_layers/engine_spec.rb` still tested `MapLayers::Locator`, removed in
  0.4.0 when `PointIndex` replaced it. The specs kept passing only because the copy they ran in (a reused
  container folder) still held the old `locator.rb`. They now test `PointIndex` on the same GeoJSON fixture
  (holes, overlaps, islands, off the map, and a unit larger than the grid). The image was never affected:
  it is built from the repository, without `locator.rb`. Found when Mark installed the gems under Ruby 3.4.13
  on the development machine and ran the specs there.

## [0.8.2] - 2026-12-26

### Changed
- **Saved snapshots are reused after a restart** (`core/snapshot_cache.rb`, `core/snapshot_file.rb`). The index
  of which call made which snapshot was kept in memory only, so every redeploy forgot it: after the 0.6.1
  deploy a repeat of `elc_map {}` made the default map again (minutes, ~450 MB) instead of reusing the one from
  that morning. It is now also written to `snapshot-index.json` in the cache folder (`MAP_LAYERS_CACHE`, the
  volume that already keeps the map layers, so production needs no compose change; `SNAPSHOT_INDEX` names
  another file) and read back at the first use after a start, less the answers past their tool's window.
  Written to a new file and renamed, so a crash never leaves half a file; a damaged or unwritable file costs
  only new snapshots, never a failed call. An answer reused after a restart is the same as one reused before.

### Documentation
- TODO.md records Elena Torres's first feedback on the ELC step, as questions for her: ELC maps suit
  multi-species studies rather than one species, and global climate grids (WorldClim, CHELSA) represent Spain
  poorly, while daily data give variables such as the interannual variability of precipitation.

Mark asked for the snapshot index to survive restarts and passed on Elena's feedback.

## [0.8.1] - 2026-12-26

### Fixed
- **The FDP Index's liveness check no longer makes the default ELC map.** The index checks a data service with a
  plain GET of its address (no parameters, 15 s timeout); for `elc_map` that meant "make the default map", so
  after each restart (the snapshot index is in memory) the first harvest of germplasm-net-tools started minutes
  of work and ~450 MB on vps80, and marked `elc_map` dead until it was done (seen after the 0.8.0 deploy). Now a
  GET of a tool's address with no query string at all answers `{"status": "no_parameters", "message": ...}` at
  once when the tool says so (`Mcp::Tool.bare_get`; only `elc_map` does). Any parameter, even an empty one
  (`?area_layer=`), runs it as before, and so do POST and MCP; the VP's calls always carry its form's fields.
  `elc_map`'s OpenAPI document says so; its MCP description does not change.

Mark asked for the fix right after the 0.8.0 checks showed the cause.

## [0.8.0] - 2026-12-26

### Added
- **The map pages as a data service of their own** (`maps/lookup.rb`): `GET /mcp/maps?key=<key>` answers with
  the address of a saved result's map page, as JSON (`key`, `map_page`, `title`, `kind`, `map`, `data`, and
  `field_waypoints` when there are points); errors as `{"error": ...}` (400 no key, 404 nothing to draw, 503
  store down). It is the endpoint of the map pages' DCAT record (`map_page` in Germplasm-NET/germplasm-net-tools,
  type `flair:Map_page`), so the FLAIR-GG Virtual Platform lists the map pages among its services and a VP user
  with a key can find the page. The page's own address holds the key in its path, which the VP cannot fill
  in, and the VP shows what a service answers, so the lookup answers with the address.
- Its OpenAPI document (`maps/openapi.rb`), written as `map_page.json` with the tools' documents by
  `bin/write_tool_openapi.rb`.

Mark decided how the map pages are published (2026-12-26): one `dcat:DataService` with a one-line API
description, typed by a new FLAIR-GG Application Ontology class `Map_page` under EDAM "Visualisation"
(operation_0337), not under `MCP_tool`, and listed in the VP ("who knows if they might have a key!?"). He
also asked whether a POST would suit; the VP calls services server-side and shows what they answer, so a
GET returning the address was chosen.

## [0.7.0] - 2026-12-25

### Added
- **Map pages** (`/mcp/maps/<key>`, `maps/`): a web map of a saved `unit_coverage`, `assign_units` or
  `elc_map` result, linked from its answer as `files.map`. Made for biologists choosing which gaps to sample:
  local laws and private or public land decide which sites can be reached, so they need to see the gaps on a
  map and zoom in. The page is drawn from the files the result saved (nothing new is stored), and shows:
  - the units coloured by status: gaps in three shades by number of occurrences, covered, banked only, no
    points; the wild occurrences and bank accessions on top; the ten largest gaps numbered, each on a real
    occurrence (the one nearest the middle of the gap's occurrences, so always inside the unit); clicking a
    gap in the list highlights its cells and zooms to its occurrences;
  - the area where the occurrences were searched (occurrence_points' GADM areas), outlined from GADM's own
    GeoJSON file as found in the map-layer catalogue, with the rest faded: an ELC category spreads over all of
    Spain, but its status says nothing about places nobody searched;
  - IGN's map and PNOA aerial photos with IGN's place names (CC BY 4.0), or OpenStreetMap, loaded by the
    browser from the publishers;
  - for a click on an ELC cell, its category, status, counts and what it is like (each variable's mean and
    range, from the saved legend); for a point, GBIF's record (its coordinate uncertainty drawn as a circle)
    or the bank's accession (its coordinates as the bank wrote them); everywhere, the coordinates and links
    for directions, OpenStreetMap or a phone's maps app;
  - every file each step saved, nanopublications included (they carry the sources, licences and dates);
  - GPX and KML waypoints of the gaps, the accessions and the occurrences in gaps, for the field; "Where am
    I?" and a layout for phones.
  ELC categories travel as a PNG in Web Mercator rows whose pixels carry category numbers; the page colours it
  and reads clicks from it, with no further calls. Layers of outlines (provinces, Natura 2000...) get their
  points coloured by unit, but their outlines are not drawn yet (TODO).
- Leaflet 1.9.4 (BSD-2-Clause) served from this server (`maps/assets/leaflet/`, checked against npm's
  sha512), under a strict Content Security Policy; and the `chunky_png` gem (pure Ruby, MIT, no
  dependencies) to write the PNG.

### Changed
- `unit_coverage`, `assign_units` and `elc_map` describe `files.map`; `unit_coverage` tells the model to
  always give the user the link. The gap-analysis Skill says the same.

### Checked
- 407 examples, 0 failures; rubocop clean (130 files). The new specs run the whole chain on an in-memory LDP
  (units, ranks, representative occurrences, point details, study area from a GADM fixture, files, GPX/KML,
  the page's security policy) and draw an ELC picture from a small GeoTIFF, checking the categories in the
  pixels and the Mercator rows.
- A local server reading the live LDP (read only), on the keys of the Papaver rhoeas analysis Mark ran from
  Claude.ai (unit_coverage 575238d0-2c50-45e5-8092-1b51830a75df): page data 583 KB in 3-6 s, picture 1378 x
  1002 (406 KB) in 5 s the first time, then from the cache; Madrid and Castilla-La Mancha outlined from
  GADM's six provinces; GPX with 1,850 waypoints. Looked at in headless Chromium at desktop and phone sizes:
  no console errors; status colours, gap highlighting, cell popups with values, IGN aerial photos at
  village scale (gap 1's cells by Colmenar Viejo), and the ELC-only page.

### Credits
- Mark Wilkinson asked for the maps after the first end-to-end analysis from Claude.ai, and supplied how the
  maps will be used, which set the design: biologists choose the easiest sites to sample given legal and
  land-access barriers, so zooming matters; the information matters, not matching the notebook's style;
  units with points are the most important view; desk first, with a field representation likely to matter
  (hence GPX/KML and the phone layout); choices are recorded on paper (so nothing is stored). His request
  for links to every downloadable file at every step, because they carry provenance, also became the page's
  list of files.

## [0.6.1] - 2026-12-25

### Fixed
- **`assign_units` could not read an ELC map by its key on the live server.** GeoTIFFs are read in byte
  ranges, and Ruby's Net::HTTP asks for gzip by default; our LDP (ldp.linkeddata.systems) then compressed
  the file and applied the range to the compressed stream, so the bytes read were gzip, not the GeoTIFF
  ("not a TIFF file"). Range requests now ask for `Accept-Encoding: identity`; the LDP then ignores the
  range and sends the whole file, which is downloaded to the cache as for any server that refuses ranges.
  Checked on the live map of Spain (key 2168fdc6-b7d9-4684-ba6d-d6cdbdfade4f): Toledo, Mulhacén and Mallorca
  in categories 135, 84 and 34, as rasterio reads the file; Lisbon outside the map. CHELSA's server still
  answers the ranges. The same fix is in our `geotiff` gem as 0.2.1 (published by Mark the same day), which the MCP now
  requires; it also refuses a compressed answer to a range request instead of misreading it.

### Changed
- **New layer records are found within a minute.** `MapLayers::Catalog.find`, asked for a layer it does not
  know, reloads the catalogue from the index and looks again, at most once a minute (`REFRESH_ON_MISS`); a
  failed reload keeps the cache as it was. Before, a layer published after the 10-minute cache was loaded
  stayed unknown until the cache expired, as happened when 0.6.0's own layer records were published.
- **`elc_map` tells a model to call again straight away** while a map is "running" or the server is "busy",
  with exactly the same arguments, and never to use a key before "done". It said "a minute or two later",
  which a model in a chat cannot do: calling again is its only way to wait, and each call already waits up
  to 50 s on the server. The gap-analysis Skill says the same.

### Checked
- The image against a stand-in LDP that answers as the live one does (a range request accepting gzip gets
  the range of the gzipped file; any other request the whole file): 0.6.0's image fails exactly as live
  ("not a TIFF file"); 0.6.1's places the points. 391 specs (the raster spec checks every range request asks
  for identity), and 66 in the gem (a local HTTP server checks the header, and that a compressed partial
  answer is refused); rubocop clean.

### Credits
- Mark Wilkinson's live check of 0.6.0 found the ELC-map bug (the map was made and saved, but could not be
  used as a layer). He asked whether the Skill should warn the model about the timeouts and caching, and then
  whether the tool's own metadata already did. It did, but with advice a chat model cannot follow; and the
  catalogue cache turned out to be our problem, not the model's.

## [0.6.0] - 2026-12-25

### Added
- **`elc_map`**, a new tool: an **ecogeographic land characterization (ELC) map** of an area, made as
  CAPFITOGEN3's ELCmapas tool makes it by default (method "kmeansbic"). The area's cells are clustered three
  times: on climate, on terrain and on soil. Each cell's category is its combination of the three clusters, so
  a gap analysis can ask which *environments* a species grows in but no bank has sampled, not only which
  provinces. Nobody publishes an ELC map of Spain as a file (searched 2026-12-25), so the tool makes one from
  the publishers' own maps, read at run time:
  - climate: CHELSA V2.1 bio1, bio12 and bio18 (1981-2010, CC0), read in byte ranges from CHELSA's global
    files;
  - soil: SoilGrids 2.0 silt, sand and available water (0-5 cm, CC BY 4.0), through ISRIC's WCS;
  - terrain: elevation from IGN's 1 km MDT (CC BY 4.0, through its WCS), slope (worked out from it, by Horn's
    method), latitude and longitude.
  These are CAPFITOGEN's default variables. Any other built-in name, or any measurement layer from
  `map_layers`, can be given per component instead.
- The clustering follows `adegenet::find.clusters` as ELCmapas calls it: standardised variables, principal
  components keeping 75% of the variance, k-means for k = 2 to 8 (10 starts each), BIC, and goodfit's
  choice of k (including its "less one"). Unlike CAPFITOGEN, each k-means is fitted on a random sample of
  50,000 cells, and then every cell goes to its nearest centre. Checked against adegenet on the Spanish map
  at 30" (761,741 cells): the same numbers of clusters (6, 6 and 6), with adjusted Rand indices of 0.95 to
  0.99 against R on all cells. The check is in `elc/parity/` (a README, the R script and the export).
- The area is the units of any layer of outlines; by default, Spain's provinces from geoBoundaries, without
  the Canaries, Ceuta and Melilla (that is, the Peninsula and the Balearics). Resolutions: 30", 150", 300"
  and 600" (about 1, 5, 10 and 20 km), on a grid lined up with CHELSA's.
- The map is **saved as a GeoTIFF** of category numbers (`files.map_geotiff`), with the legend (each
  category's clusters, cells, and the mean, minimum and maximum of each variable) as CSV, the answer as
  JSON, and a nanopub that cites every map read. **Its key works as a layer in `assign_units`**: each point
  gets its ELC category as its unit, labelled by its clusters ("climate 2, terrain 3, soil 1"). So
  `unit_coverage` compares wild occurrences and accessions by ELC category, as it does for any layer.
- Maps take minutes (about 4 for Spain at 1 km), longer than Cloudflare waits for an answer (100 s). So
  `elc_map` makes each map in the background, one at a time (`elc/jobs.rb`), and answers within 50 s: a
  call that finds its map still being made gets status "running", and the same call again gets the map
  when it is done. The map is then reused for 30 days, like any snapshot.
- WCS: a record can ask for a coverage in longitude/latitude (`dct:conformsTo` EPSG:4326 or 4258) when the
  coverage is kept in a system this server does not project into (SoilGrids' Homolosine). The service then
  reprojects and resamples it (subsettingCrs, outputCrs, scaleSize). The endpoint's own query parameters
  (MapServer's `map=`) are kept.
- `gnl:noDataValue` in the vocabulary: a raster's no-data value, for files that do not say it (SoilGrids'
  WCS answers use 0).
- `geotiff` 0.2.0 (our gem): `Geotiff.write`, a GeoTIFF writer (Deflate, nodata, EPSG codes), which the ELC
  maps are written with.
- New gems: `numo-narray-alt` (numeric arrays in C; no system libraries) and `rumale-decomposition` (PCA,
  pure Ruby). Rumale's own k-means was too slow on 700,000 cells (203 s for a single fit), so
  `elc/kmeans.rb` is ours, on numo.

### Changed
- `assign_units` takes an ELC map's key as `layer`. A category raster's units can carry labels
  (`Distribution#unit_labels`).
- The DescribeCoverage parsing moved from `wcs_coverage.rb` to `wcs_description.rb`.

### Checked
- Live, through the tool itself (`ElcMap.make`, no LDP), with the defaults: the Peninsula and the Balearics at
  30" (a 1,636 × 936 grid, 761,741 cells in the area), every source read from its publisher, in 146 s with a
  peak of 448 MB of memory. 6 clusters in each component (1, 3 and 2 principal components kept), 170
  categories. The answer to the model is 20 KB (about 5,000 tokens). A drawing of the same map shows
  the Duero and Guadalquivir basins, the Ebro valley and the Sistema Central, with a clean Portuguese border.
- Against adegenet (R) on the same tables: see `elc/parity/README.md`.
- The image (174 MB; numo compiled in its build stage), with the layer records injected and a throwaway
  stand-in LDP: Madrid and Toledo at 150" answered "running" after 50 s, then "done" on the next call (64 s,
  peak 236 MB, 94 categories); all four files saved; `assign_units` by the key placed Toledo in category 38
  ("climate 2, terrain 6, soil 2"), as rasterio reads the saved GeoTIFF; central Madrid in none (SoilGrids
  maps no soil under cities: now said in the tool's description and the Skill); the repeat call reused the
  snapshot.
- 390 specs (35 new: the engine's parts on data small enough to check by hand, and the tool end to end with
  stand-in publishers, through `assign_units` by key); rubocop clean.

### Credits
- Mark Wilkinson asked for an ELC map tool once it was clear none could be downloaded ("Is it something that
  we can generate dynamically, as an MCP tool?"). He made the design calls: rumale's gems for the statistics;
  CAPFITOGEN's default variables until Elena Torres gives her view; the map saved as a file *and* usable as
  a layer; the Peninsula and the Balearics by default. He asked whether R or Python would be faster, and
  heard that they probably would be (roughly 10 times, an estimate), at the cost of a second language in the
  image to scan and patch. He chose to stay in Ruby, provided our clustering was checked against R's. That
  check is `elc/parity/`.

## [0.5.0] - 2026-12-25

### Added
- **Raster layers** (slice 1c): `assign_units` reads grids as well as outlines, with our own
  [`geotiff`](https://rubygems.org/gems/geotiff) gem (pure Ruby, no dependencies; source in `gems/geotiff`,
  published on RubyGems as 0.1.0). Two ways in, both fetching only the area around the points:
  - an **OGC Web Coverage Service** (`map_layers/wcs_coverage.rb`): DescribeCoverage gives the grid's
    coordinate system, axis names, extent and cell size; GetCoverage then fetches a GeoTIFF of the points'
    box, with a cell to spare on each side. Axes are named as the coverage names them, so the EPSG:4326
    axis-order trap cannot bite. A WCS that answers with an exception report has its message passed on;
  - a **GeoTIFF on the publisher's server** (`map_layers/raster.rb`), read in parts with HTTP Range requests;
    a server that refuses ranges gets the whole file downloaded to the cache instead.
- **Measurement layers**: a layer whose cells are values (`gnl:cellValue gnl:Measurement`, e.g. rainfall in
  mm) gives each point a `value`, and the summary gives `with_value`, `without_value` and the spread of the
  values (min, quartiles, max, mean). The saved CSV gains a `value` column for such layers only; the
  nanopub describes how the values were read. A category grid (`gnl:Category`) gives each point a unit, the
  cell's code. `map_layers` says which a layer `gives`: units, or a value per point.
- **MITECO's mean annual precipitation is usable**, through MITECO's own WCS (1 km grid, CC BY 4.0): the
  record in germplasm-net-map-layers gains the WCS distribution. All 8 listed layers are now usable.
- `Projection.from_epsg`: longitude/latitude (EPSG:4326, 4258) and UTM on WGS 84 (326zz, 327zz) and ETRS89
  (258zz), as grids name their systems.
- Vocabulary (`vocab/map-layers.ttl`): `gnl:cellValue`, `gnl:CellValueKind`, `gnl:Category`,
  `gnl:Measurement`, and `gnl:coverage` (the WCS coverage a distribution names).

### Changed
- `unit_coverage` refuses a measurement layer's results, saying why (there are no units to compare).

### Checked
- On MITECO's live WCS, the precipitation at each of 9,110 GBIF points of *Papaver rhoeas* is exactly what
  rasterio and pyproj read from the same GetCoverage answer (9,071 with a value, 39 without, none differ).
  The whole set took 1.4 s and two requests.
- The `geotiff` gem itself was checked cell by cell against rasterio (14 kinds of GeoTIFF: strips and tiles;
  none, LZW and Deflate compression; both predictors; integer and float cells; classic and BigTIFF), and over
  HTTP against CHELSA's 115 MB global file: 9,110 points identical to rasterio, in 3 requests.

### Credits
- Mark Wilkinson set the direction: a raster reader first, with an ELC map tool as one of its targets; the
  reader made into a gem for everyone to use; then wired into the MCP. He published the gem on RubyGems,
  and pointed at the `geoloader` gem to check before writing our own (it loads files into GeoServer and
  cannot read cell values).

## [0.4.0] - 2026-12-25

### Added
- **Shapefile layers** (slice 1b): `assign_units` reads a publisher's zipped shapefile, record by record.
  MITECO's potential vegetation series and Natura 2000 sites can now be used, and `map_layers` marks them
  usable. Natura 2000's 193 MB shapefile is read in 4.4 s for 9,110 points, with a peak of 91 MB of memory:
  only the records near the points are decoded, and each polygon is tested and let go.
- **Points are projected into the layer's coordinate system** (`map_layers/projection.rb`), read from the
  shapefile's `.prj`: longitude/latitude, or Transverse Mercator (UTM) by the Krüger series (Karney 2011).
  It agrees with PROJ to well under a millimetre, also on MITECO's zone 30 stretched over the Balearics. Other
  datums (e.g. ED50, about 200 m away in Spain) and projections are refused, not silently shifted.
- The attribute tables are read with the `dbf` gem (pure Ruby). Their encoding is never guessed by a library:
  the `.cpg` file first, then the table's code page byte, then strict UTF-8 if the bytes are valid UTF-8,
  else Windows-1252 (MITECO's vegetation series has no `.cpg` and Windows-1252 names).

### Changed
- GADM's provinces and municipalities now come from GADM's shapefile, its preferred distribution: names keep
  their spaces ("Ciudad Real", where the GeoJSON had "CiudadReal"). The unit identifiers (`GID_2`, `GID_4`)
  are unchanged. The GeoJSON is still used when the shapefile cannot be had.
- Points are now indexed instead of units (`map_layers/point_index.rb`, replacing `locator.rb`), and a
  detailed outline's edges are filed into horizontal strips before many points are tested against it
  (`Geometry::EdgeStrips`): 9,110 points in MITECO's vegetation series went from 118 s to 0.8 s.
- Running the tests now needs Ruby 3.3 or later (the `dbf` gem); the image runs Ruby 3.4.

### Fixed
- When a layer's shapefile and GeoJSON both fail for the same reason (the publisher's server is down), the
  note gives the reason once, not twice.

### Checked
- On the publishers' own files (GADM levels 2 and 4, the vegetation series, Natura 2000 with Alberto
  Cámara's TIPO A/B/C filter), every one of 9,110 GBIF points of *Papaver rhoeas* and 5 FLAIR-GG accessions
  got exactly the same units as geopandas (GDAL, GEOS and PROJ) gave. Province coverage from GADM's shapefile
  is 21.1%, as in Alberto's notebook.

### Credits
- Mark Wilkinson asked for the shapefile reader next, after the questions for Alberto and Elena.

## [0.3.1] - 2026-12-25

### Changed
- The reference-notebook hint in the descriptions of `species_location` and `iucn_endangerment_status` no
  longer tells an agent whose fetch tool is restricted to look for another tool with broader network
  access: that invited agents to work around their client's limits. Reading the notebook is now optional;
  an agent that cannot read it presents the data plainly and invents nothing. A spec keeps it that way.
  The same paragraph is removed from the FLAIR-GG VP's own copies of these tools.
- `map_layers` says whether each layer can be used now: `usable` (true or false) and, when false,
  `not_usable_because` ("This server cannot read shapefile maps yet..."); the answer counts the usable
  layers and lists them first. Natura 2000 and the vegetation series (shapefiles only) and precipitation
  (a WMS) were listed with nothing to say that `assign_units` would refuse them. The gap-analysis Skill
  now chooses only usable layers and tells the user about the others.

### Credits
- Claude, on claude.ai, flagged the paragraph while using the tools; Mark Wilkinson passed the finding on
  and asked for it to be fixed. Mark then asked whether Claude's summary of the tools was correct and
  complete, which showed that `map_layers` presented unreadable layers as usable.

## [0.3.0] - 2026-12-25

### Added
- **`occurrence_points`**: saves every GBIF occurrence of a species in one or more areas (a country code, a
  GADM id, or a place name GADM knows; several areas are joined) and answers with a summary and the key: no
  points. Records without coordinates, with geospatial issues, or marked absent are left out; all kinds of
  record are kept and counted. Up to 20,000 points, fetched four pages at a time (9,110 in 24 s); beyond
  that, `capped` and a note say so. The nanopub credits GBIF and every contributing dataset.
- **`unit_coverage`**: the comparison at the heart of a gap analysis. It takes two `assign_units` keys (wild
  occurrences, bank accessions) made with the same layer and counts on every point: coverage as Alberto
  Cámara's notebook defines it (units with both / units with occurrences), the gaps (most occurrences
  first, each with the centre of its occurrences, ready for `collection_timing`), the covered units and
  the units only the banks have. Lists are capped at 50, with the full list saved.
- `assign_units` takes **`points_key`**: the key of a saved set of points (from `occurrence_points` or
  `species_location`, whose converted decimal coordinates are used), up to 50,000 points, instead of
  points written out. The nanopub cites the points file it read.
- **Alternative layers** (`gnl:alternativeLayer`, new in the map-layers vocabulary): when none of a layer's
  sources can be read, `assign_units` uses the alternative and says why in `notes`; `source.layer` names
  the layer used and `source.layer_requested` the one asked for. GADM's provinces and municipalities now
  have geoBoundaries' (from INE and IGN) as alternatives: GADM's file server has not answered since the
  morning of 25 December. `unit_coverage` refuses to compare results made with different layers.
- `skills/gap-analysis/SKILL.md` (repository root): the gap analysis as a Skill composed of these tools.
- Two rules in the server's instructions to the model: never count or compute from the rows of a
  shortened answer (use its summary, or pass its key), and pass keys between tools, never copied points.

### Changed
- A shortened bank answer's note reads "at most N rows a bank are shown" instead of "each bank shows its
  first N".

### Credits
- Mark chose to build the end-to-end tools before the shapefile reader, after asking whether a gap
  analysis could be done accurately from a chat window at all when tool answers are cut short; that
  question is what keys between tools answer. He accepted geoBoundaries as GADM's backup on the condition
  that it was accurate and fully credited, which is why it was checked point by point first, and asked
  for the server to tell the model never to compute from shortened answers.

## [0.2.6] - 2026-12-25

### Changed
- **Every answer stays under about 12,000 tokens** (about 36,000 characters of JSON; `core/answer_budget.rb`),
  documented in the README with an estimated cost: at about $4 per million input tokens, at most about
  $0.05 an answer. A shortened answer says so in `notes`, with how many rows were left out and where they
  are. The server logs each answer's size and warns if one is ever over.
- `species_location` and `iucn_endangerment_status` now save their complete result in the LDP (CSV with a
  bank column, the complete answer as JSON, and a nanopub crediting the banks that answered) and answer with
  a summary, each bank's first rows (as many as fit), `notes` and `files`. Their answers change shape:
  `{"species_name", "summary", "banks", "notes", "files"}` and `{"summary", "banks", "notes", "files"}`.
  `iucn_endangerment_status` no longer passes on each bank's raw CSV: it parses the rows and counts species
  per category (`by_category`), so "how many" questions are answered from complete counts. Both now
  answer with a dated snapshot, reused for 24 hours, like the other tools that save files.
- `keyword_search` and `sparql_query` answer `{"results"|"rows", "total", "shown", "notes"}`: the first matches
  that fit, how many there are, and how to see the rest.
- `assign_units` lists at most 50 units in its summary (`units_total`, `units_not_shown`), as it already
  listed points only up to 100. Its saved JSON is now complete: every unit and every point.
- A server that has not accepted the connection within 10 seconds counts as not answering (the open
  timeout), whatever time its answer may take. Before, a dead map publisher kept a call waiting the
  fetcher's whole 120 seconds.

### Credits
- Mark set the limit and its documentation from the cost of current models ("about $4 per million input
  tokens ... I think that is actually a reasonable upper-limit"), after warning that sending large data to
  the LLM layer "would burn through tokens like crazy", and chose how each tool should shorten its answer:
  a summary and a key where the data deserve saving, a capped list for quick lookups, and the same answer
  for every way in.

## [0.2.5] - 2026-12-25

### Changed
- A tool's REST address answers **503** (not 502) when a data source fails. Cloudflare, in front of
  production, replaces an origin's 502 and 504 with its own page ("error code: 502"), so the message saying
  which source failed never reached the VP form. It passes 503 through. The OpenAPI documents say 503.
- `assign_units` says plainly when the fault is at the publisher: "The map service iepnb.gob.es, run by
  … (MITECO), is not responding (HTTP 503). … This is a problem at the publisher, not in Germplasm.NET; try
  again later." (any HTTP 5xx, or no answer).

### Added
- **A short retry** for every GET to an outside service (`Http.with_retries`, also file downloads): up to two
  more tries, after 1 s and 2 s, when the service answers 502, 503 or 504 or the connection fails at once.
  A timeout is not retried (it already took the whole timeout), nor a POST, nor any other answer, so a
  service that is really down still gives its honest error within seconds.

### Fixed
- The IEPNB provenance regions work again: the WFS moved from geoserver.iepnb.es (HTTP 503 since
  2026-12-24) to iepnb.gob.es, where MITECO's directory of spatial data services lists it. Only the layer
  record changed (Germplasm-NET/germplasm-net-map-layers), so it worked on 0.2.4 already; the spec fixture
  follows it.

### Credits
- Mark decided all of the above, and ruled out caching publishers' data to ride out their outages
  (republishing risk, licence changes nobody checks); uptime monitoring of every Germplasm.NET data
  service comes later, as a service of its own. The search for a second distribution he asked for found
  that the service had simply moved.

## [0.2.4] - 2026-12-25

### Changed
- The map-layer vocabulary has its permanent namespace, `https://w3id.org/germplasm-net/vocab/map-layers#`
  (w3id.org PR 7657, merged; it redirects to the Turtle file on GitHub Pages). `map_layers` and
  `assign_units` look for `gnl:MapLayer` records under the new namespace only, so this release goes live
  together with the layer records in Germplasm-NET/germplasm-net-map-layers, which use it too.

### Credits
- Mark asked for the w3id identifiers, and for the PR to say the vocabulary will grow.

## [0.2.3] - 2026-12-24

### Changed
- `collection_timing` takes places and a circle (latitude/longitude/radius_km) together: the circle is one
  more area to compare, and only the places are widened when thin. Before, giving both was refused, so a VP
  form with every field filled in failed. Its example now fills every argument.
- Each tool's OpenAPI document describes only the GET, so the VP's form shows one field per argument and no
  second, JSON request-body box. The server still takes POST with the arguments as a JSON object, and the
  document's description says so.

### Credits
- Mark checked the live form after 0.2.2, saw that it was not what he had asked for (every field filled
  with a working example), and made both decisions above.

## [0.2.2] - 2026-12-24

### Added
- **Example calls in every tool's OpenAPI document**, as UniProt's SPARQL description gives one. A tool
  declares complete calls that work as given (`Mcp::Tool.example`). The first is the main one: each
  argument's value is that parameter's `schema.example`, which forms such as the FLAIR-GG Virtual
  Platform's start with. Every call is also listed, by name, in each parameter's `examples` (and in the POST
  body's). `collection_timing` has two, by province and around a point, because it takes one or the other.
  The examples are not sent through MCP, whose descriptions already give the model an "e.g.".

### Changed
- `GET /mcp/tools/<name>` takes what a web form sends: an empty value counts as not given, and a list may
  also be one JSON array (`bounding_box=[-4.0, 40.0, -3.5, 40.6]`) as well as a repeated parameter. The
  VP's form sends every field once, empty or not, so before this a VP call with an empty field failed.

### Credits
- Mark asked for the examples, to be polite to our users, pointing at UniProt's SPARQL description.

## [0.2.1] - 2026-12-24

### Added
- **Every tool is a data service of its own**, at `/mcp/tools/<name>`: GET with the arguments as query
  parameters, typed by the tool's schema (`core/query_arguments.rb`; a list of plain values is a repeated
  parameter, a list of objects is JSON), or POST with the arguments as a JSON object. The answer is the
  tool's JSON, exactly what `tools/call` returns. 400 for the caller's mistakes, 502 when a source is down;
  the same token rule and CORS as `/mcp`. `GET /` lists each tool's address. Under `/mcp/` so the vps80
  proxy needs no change.
- `core/tool_openapi.rb` and `bin/write_tool_openapi.rb`: one OpenAPI 3.0 document per tool, describing its
  own address (one query parameter per argument; POST too when an argument holds objects), with the MCP
  server and tool name in `x-mcp`. They are the `dcat:endpointDescription` of the tools' DCAT records in the
  new Lean FDP `Germplasm-NET/germplasm-net-tools`, where each tool is its own `dcat:DataService` with its
  own `dcterms:type`. The FLAIR-GG VP's own parser builds one form field per argument from them.
- **Dated snapshots** (`core/snapshot_cache.rb`). A tool that saves files (`collection_timing`,
  `assign_units`) labels its answer `snapshot`: when it was made, whether it was reused, and that it should
  be shared by its key or files, not by the call. The same tool with the same arguments within 24 hours
  reuses the snapshot instead of saving a new one, so reloads, proxy retries and link previews do not fill
  the LDP; today's sources do not change from minute to minute. Each tool can set its own window
  (`snapshot_window`), for future tools over fast-changing data (IoT, streams). At most 100 kept in memory;
  a failed save is never reused.
- Answers at `/mcp/tools/` carry `X-Robots-Tag: noindex, nofollow`.

### Changed
- Base image `ruby:3.4-slim` (was `ruby:3.2-slim`: Ruby 3.2 is end of life and its image is no longer
  rebuilt), with a Debian security upgrade at build time, and `puma` 7.2.5 (was 6.6.1). Trivy, high and
  critical: 141 findings, 7 critical, before; 52 high, 0 critical, after (none of the 52 has a Debian fix
  yet). The test suite passes under Ruby 3.4.13 and 3.2.4.

### Credits
- Mark Wilkinson set the design: modularity first. Each function is a data service in its own right, with
  its own DCAT record, `dcterms:type`, address and OpenAPI document; the VP calls it by type like any other
  service, and MCP is only the way in for AI chat. He also settled the snapshot semantics: the data change
  constantly, so a GET is a snapshot, users share its output, and the nanopublication says when it was made.

## [0.2.0] - 2026-12-24

The first slice of gap analysis: map layers, found through DCAT and read from
their publishers.

### Added

- `map_layers`: lists the map layers registered with the germplasm FDP
  Index for an area, a theme or a word, each with its unit kind, publisher,
  licence and formats. A layer published in parts (a DCAT 3
  `dcat:DatasetSeries`) is listed once, with its parts.
- `assign_units`: places points (up to a capped list, given inline) in the
  units of one layer, and saves the result to the LDP as CSV, JSON and a
  nanopublication. The nanopublication credits the publisher's own
  distribution: its licence, publisher, retrieval time and the publisher's
  Last-Modified date. On a layer in parts, it uses every part that covers
  the points. Reads GeoJSON (longitude/latitude) and WFS 1.0.0 layers;
  shapefiles and WMS layers answer "not supported yet" until the next
  slices.
- `map_layers/`: the engine. Point-in-polygon by the even-odd rule over
  every ring (holes and multipart polygons work), a grid locator, a GeoJSON
  reader, a WFS reader that fetches only the points' area and corrects the
  axis order, and a disk cache that revalidates with the publisher
  (conditional GET) and falls back to its copy, saying so, when the
  publisher is down. Zip files are read with the rubyzip gem, plus our own
  CRC check (rubyzip does not verify it).
- The layer records live in their own Lean FDP,
  `Germplasm-NET/germplasm-net-map-layers`
  (https://germplasm-net.github.io/germplasm-net-map-layers/), registered
  with the germplasm FDP Index on 2026-12-24; the few terms DCAT lacks are
  in `vocab/map-layers.ttl`. Every record points at the publisher's own
  file or service: nothing is copied.
- `core/sparql.rb` and `core/germplasm_index.rb`: SPARQL and the FDP Index
  client, moved to `core/` because they are not FLAIR-GG's.
- CORS on `/mcp` (`MCP_CORS_ORIGIN`, default `*`), so browser notebooks can
  call the tools. Behind a proxy that adds its own headers, set it empty.
- `../examples-of-use/gap-analysis/`: a plain Jupyter copy of Alberto
  Cámara's gap-analysis notebook (Papaver rhoeas), credited and under his
  MIT licence, with its steps being replaced by MCP calls. Its province
  step matched his geopandas join for every point (GBIF 1,629/1,629,
  germplasm 5/5), and it prints each result's citation from the saved
  nanopublications.

### Changed

- The image keeps downloaded layer files in `/var/cache/germplasm-net-layers`
  (`MAP_LAYERS_CACHE`); both compose files mount a named volume there, so
  the cache survives restarts.

### Credits

Alberto Cámara's notebook is the analysis these tools are rebuilding, step
by step; it is the reference every result is checked against.

Mark Wilkinson set the design: gap analysis as a Skill that composes small,
reusable tools; global, not Spanish, with layers discovered through DCAT and
read from their publishers at run time, each result acknowledging its
sources; Ruby inside this server, with no new container and no native GIS
libraries. He asked that RubyGems be scanned before writing anything by
hand ("Reuse is a core principle of my group"), which replaced our zip
reader with rubyzip. He chose a plain Jupyter notebook over JupyterLite,
one parent record for the two vegetation maps, and the
Germplasm-NET/germplasm-net-map-layers repository. He spotted that the
notebook's UTF-8 problem ("LeÃ³n") is one he meets across all his projects,
and corrected the spelling of Alberto's name. Before registering, he asked
for a test of the Lean FDP Index on its first FDP that is not a bank; that
test found three losses in the index (fixed in Lean-FDP-Index 0.13.0) and
led to the records' new address. He agreed to mark stop-gap licences where
MITECO states none, as an exception for this project only, and is writing
to MITECO offering our help.

## [0.1.0] - 2026-12-22

### Added

- The MCP server: `POST /mcp` (JSON-RPC 2.0, Streamable HTTP), with the
  protocol code adapted from CBGP-Databases. Every tool gets a one-line
  summary, a title, read-only annotations and schema-level parameter
  guidance. Optional bearer token (`MCP_TOKEN`).
- `wfo_name_match`, moved from the FLAIR-GG VP (0.4.8) with the same name,
  wording and output. Its 13 VP tests came with it.
- The FLAIR-GG source (`flair_gg/`), moved from the VP with the same tool
  names, wording and output: `keyword_search`, `species_location`,
  `iucn_endangerment_status` and `sparql_query`, plus the coordinate parser
  and its tests. The tools reach FLAIR-GG as any outside client would: the
  VP's public `/keyword-search` and `/retrieve-services` endpoints, each
  bank directly, and the FDP Index with this server's own token
  (`FLAIR_GG_INDEX_TOKEN`). Checked live on 2026-12-21: `species_location`
  for Narcissus bujei gave exactly the VP tool's answer, and `sparql_query`
  with the server's own Index token listed the 6 VP-discoverable banks and
  refused a non-SELECT query.
- `collection_timing`, moved from the FLAIR-GG VP (0.4.9) into its own
  folder, `germplasm_bank_utilities/`, with the same name, wording and
  output. Its GBIF and iNaturalist code became the `gbif/` and
  `inaturalist/` clients. It reaches the banks through the VP's public
  service discovery. Its 28 VP tests came with it, plus tests for the LDP
  account, a missing LDP, a missing public address, and the tool's MCP
  error and annotations. It is marked not read-only, because it saves
  files. Checked live on
  2026-12-21: Eruca vesicaria in Albacete gave exactly the VP tool's
  monthly counts in every row, and the same 14 bank collections.
- The tool saves its three files (`<key>.csv`, `<key>.json`, `<key>.trig`)
  in this server's own LDP folder (`LDP_HOST`, `LDP_USERNAME`,
  `LDP_PASSWORD`, `LDP_FOLDER`), not the VP's. The "Notebook key" line
  names that folder, because notebooks that look for keys in the VP's
  folder will not find these files.
- Chart routes `GET /charts/collection-timing.svg?d=...` and
  `GET /charts/collection-timing/<key>.svg`. Links are built from
  `PUBLIC_URL` (on vps80, `https://simple-chat.linkeddata.systems`).
  Without it the tool gives no chart link.
- Nanopublications are written as TriG by `core/nanopub.rb`, by hand,
  instead of with the rdf gems the VP uses. The specs read them back with
  a real TriG parser, `rdf-trig`, which is a test-only gem and not in the
  image (still 151 MB).
- The HTTP helper follows redirects on GET (up to 5). The BGV bank's SPARQL
  services are reached through `w3id.org`, which redirects.
- A tool can declare itself unavailable on a deployment (`sparql_query`
  without an Index token). It is then left out of the tool list.
- Two-stage Docker image (151 MB, non-root) and a docker-compose file that
  publishes on 127.0.0.1 only.

### Changed (compared with the VP's copy)

- HTTP calls use Ruby's own `Net::HTTP` instead of the `rest-client` gem,
  which has had no release since 2019.
- When World Flora Online refuses a request or fails with an HTTP error, the
  tool now reports "World Flora Online is not answering properly". It no
  longer reports every name as unmatched. On 2026-12-21 WFO's whole site
  was answering automated clients with a Cloudflare challenge (HTTP 403),
  and the VP's copy said "WFO's server failed on this name" for every name.
- Every outside call names the project in its User-Agent:
  `germplasm-net-mcp/<version> (+https://github.com/wilkinsonlab/germplasm.net)`.
  WFO's operators can then see who is calling, and let us through their bot
  filter if they agree.
- When WFO rejects a whole batch of names, the tool asks again in halves
  rather than name by name. One bad name in 50 now costs about 12 extra
  requests instead of 50. A call sends at most 20 extra requests. Names not
  asked about again are marked "Not checked" instead of being sent again.
  WFO's API page asks users not to scrape it; this keeps one call (at most
  200 names) to 24 requests or fewer.

Mark Wilkinson asked for WFO's licence and terms to be checked against our
use (the data is CC0; the API page asks for no scraping). He then asked for
the project URL in the User-Agent and a cap on the retries, and for the VP
to send the same name so one WFO rule would let both servers through.

Mark Wilkinson chose that `collection_timing` saves into this server's own
LDP folder rather than the VP's, and named its public address. While
porting it, a live check showed that the banks refuse a SPARQL query whose
line breaks are sent encoded (HTTP 400). The VP sends it on one line, and
so does this server now.

Mark Wilkinson set the layout (one folder per source, `core/` for the
protocol) and the source names, and placed `collection_timing` in its own
`germplasm_bank_utilities/` folder for the next slice.

Mark Wilkinson decided to take the MCP layer out of the FLAIR-GG VP into
its own project, so it can grow into a suite of conservation tools beyond
FLAIR-GG. He decided it should be deployable on its own, and placed it in
the Germplasm.NET repository.

### Changed (2026-12-22: the Lean FDP Index)

- 2026-12-22: the FDP Index is now the Lean FDP Index,
  `https://germplasm.linkeddata.systems/sparql`. Mark moved the VP there
  and switched the old reference-implementation index off. Its SPARQL is
  open, so `sparql_query` is always offered, and `FLAIR_GG_INDEX_TOKEN`
  is optional: it is sent only when set. Checked live without a token: the
  tool's Example 1 lists the 6 discoverable banks, and Example 4 returns a
  contact for every row.

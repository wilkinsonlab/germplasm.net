# TODO: Germplasm.NET MCP server

State on 2026-12-26: **0.8.2 is LIVE** on vps80 (snapshots survive restarts, checked across a live restart).
`https://vp.linkeddata.systems/mcp` serves eleven tools: `wfo_name_match`, `keyword_search`,
`species_location`, `iucn_endangerment_status`, `sparql_query`, `collection_timing`, `map_layers`,
`assign_units`, `occurrence_points`, `unit_coverage` and `elc_map`, plus map pages of saved results
(`/mcp/maps/<key>`, and `GET /mcp/maps?key=` for the VP). This server is the only home of the MCP tools: the
VP dropped its copies in 0.4.15, and its old addresses redirect here. Two agents use it: Claude.ai (connector
"Germplasm MCPs") and Hermes, each with the gap-analysis Skill. Every tool, and the map pages, is a data
service with its own DCAT record (Germplasm-NET/germplasm-net-tools), listed in the VP.
Recent releases: 0.8.2 snapshots kept across restarts; 0.8.1 no ELC map for the index's liveness check;
0.8.0 the map pages as a data service; 0.7.0 map pages; 0.6.x `elc_map`; 0.3.0 the end-to-end gap analysis
(see CHANGELOG.md).

## Before it can go live

- [x] ~~**LDP account (Mark).**~~ Decided 2026-12-22: on vps80 this server shares the VP's LDP account
      and folder (`LDP_FOLDER=/DAV/home/LDP/FLAIR/`), set in the VP's docker-compose file, where both
      servers are deployed together.
- [x] **Files can be read publicly.** Checked 2026-12-24: a live `collection_timing` run (Eruca vesicaria,
      Albacete; key d581b543-fe11-4979-bd67-aec5869b1f3b) saved its `.csv`, `.json` and `.trig` in
      `/DAV/home/LDP/FLAIR/`. All three, and the chart at `/charts/collection-timing/<key>.svg`, open
      without a login (HTTP 200). The counts matched the VP's tool exactly.
- [x] **Public address.** Settled 2026-12-22: lighttpd routes `/mcp` and `/charts/` on
      `vp.linkeddata.systems` to this server, so `PUBLIC_URL=https://vp.linkeddata.systems`
      (`simple-chat` is the Hermes web UI and sends everything to its login page).
- [x] ~~**FDP Index token on vps80.**~~ Not needed since 2026-12-22: FLAIR-GG moved to the Lean FDP Index
      (`https://germplasm.linkeddata.systems/sparql`, open), and the old index is switched off.
- [x] **Deployed on vps80** (2026-12-22, by Mark).
  - Build and push `markw/germplasm-net-mcp:0.1.0` (151 MB, `ruby:3.2-slim`, runs as non-root), and
    scan it with Trivy.
  - `docker compose up -d`. The server listens on 127.0.0.1:4568.
  - Route `/mcp` and `/charts/` through the reverse proxy over HTTPS.
  - Check memory use first: on vps80, RAM is the limit, not disk.
- [x] **Released.** 0.1.0 is dated 2026-12-22 (the day the image was built and deployed) and tagged
      `mcp-v0.1.0`. The image's code was checked file by file against the tagged commit.

## Wiring it into the agents

- [x] **Hermes** (done by 2026-12-26). Registered as `flair-germplasm-search-sparql` at
      `https://vp.linkeddata.systems/mcp`, with no `MCP_TOKEN` (the endpoint is open, as Claude.ai's
      connector needs). SOUL.md points to the tools and to the gap-analysis Skill, which runs in Hermes
      (`~/.hermes/skills/`); its test answer (Papaver rhoeas by province, key fc21d155) matched the saved
      result. Suggested, not yet done: raise `skills.index_desc_limit` (default 60 characters). Hermes notes:
      `~/.claude/projects/-home-osboxes-CODE-CBGP-Databases/memory/reference_hermes_deployment.md`.
- [x] **Claude.ai connector**: "Germplasm MCPs", open endpoint.
- [x] **Confirmation prompts.** `collection_timing` is marked as not read-only, because it saves files, yet
      Claude.ai runs it without asking for confirmation. Mark wants exactly that, for now (2026-12-24).

## Afterwards

- [x] ~~**Alberto's notebooks.**~~ Settled by sharing the VP's LDP folder: keys from this server open at
      the same `.../DAV/home/LDP/FLAIR/{}` address the notebooks already use. (The notebooks' old host name,
      `bgv.cbgp.upm.es`, is a separate question.)
- [x] **Retire the VP's copies** of the tools: done in VP 0.4.15 (deployed 2026-12-26). The VP has no MCP
      code left; its old MCP and chart addresses redirect here (308 and 301, checked live).

## Open decisions (Mark)

- [x] **Tool names: no prefixes** (closed by Mark, 2026-12-26). Clients already show each tool with its
      server's name (Claude.ai "Germplasm MCPs", Hermes `mcp_<server>_<tool>`), and narrow, specific names with
      the trigger rule first in the description do more against mis-triggering than a prefix would.
- [ ] **WFO.** Since about 2026-12-21, World Flora Online answers automated clients with a Cloudflare
      challenge (HTTP 403), so `wfo_name_match` cannot work. One option is to email Roger Hyam asking WFO
      to let our User-Agent through: both servers send `germplasm-net-mcp` and
      `https://github.com/wilkinsonlab/germplasm.net`, and both run on vps80. Hosting the WFO list
      ourselves, or staying on the public API, is still being discussed with Alberto; leave it open.
      Expect it to take a couple of weeks, over Christmas (Mark, 2026-12-24).
- [x] **An ELC map for Spain: we make our own** (settled 2026-12-26). No ELC map of Spain is published as a
      file (searched 2026-12-25: Zenodo, CAPFITOGEN, GitHub, the papers' supplements; the maps exist only as
      figures: Parra-Quijano, Iriondo & Torres 2012a, Genet Resour Crop Evol 59:205-217, 27 units; Rubio Teso
      & Iriondo 2019, Sustainability 11:5882, 49 categories). Elena Torres, the 2012 map's co-author, cannot
      obtain its file, nor reproduce it (Mark, 2026-12-26), so that route is closed. `elc_map` (0.6.0) makes
      one with CAPFITOGEN's default method from CHELSA, SoilGrids and IGN, checked against adegenet
      (`elc/parity/`); comparing it with the 2012 map can only be by eye, against the paper's figure.
- [ ] **Questions for Elena on `elc_map`**, still open:
  - [ ] **The variables.** We use CAPFITOGEN's defaults (Mark, until Elena gives her view). The 2012 map
        and Rubio Teso & Iriondo 2019 used others; which does the study want?
  - [ ] **170 categories.** CAPFITOGEN's default method on these inputs gives 6 clusters per component and
        170 categories for the Peninsula and the Balearics at 1 km; the published maps had 27 and 49. Is
        that a problem for the analysis (many small categories, few points in each), and should
        `max_clusters` or the variables change?
  - [ ] **The Canaries.** Left out by default, as the 2012 map did. CHELSA-CanaryClim (EnviDat,
        doi:10.16904/envidat.692) could give the islands their own climate layers later.
  - [ ] **Points in cities.** A cell missing any variable has no category, and SoilGrids maps no soil under
        cities. In the live check (Papaver rhoeas, Madrid and Castilla-La Mancha, 2026-12-25) 345 of 2,727 GBIF
        occurrences (12.7%) fell in no category. Accept it (as CAPFITOGEN's method would), or fill the soil
        variables in cities from the nearest cells?
  - [ ] **The licence of a generated map.** The map is ours, made from CC0 and CC BY 4.0 maps. The nanopub
        lists every source; should the map itself say CC BY 4.0?
  - [ ] **Elena's feedback on the ELC step (2026-12-26, passed on by Mark; for when she can advise us
        directly).** Two points, summarised from her message:
        1. *ELC maps suit multi-species studies, not one species.* The environmental factors that limit a
           species' distribution are species-specific, so a single-species study would need an ELC map per
           species, made from only the relevant variables, which are hard to identify for most wild
           species. For Eruca vesicaria her group assessed ecogeographic representativeness with a different
           method. ELC maps are what they used for many species at once: e.g. a Spanish Ministry of
           Agriculture project that found where 521 crop wild relatives should be conserved.
           To ask her: which method for one species (so the Skill can offer it), and should the Skill say
           that an ELC gap analysis of one species is a rough guide only?
        2. *Global climate grids represent Spain poorly.* WorldClim and CHELSA (which `elc_map` uses) are
           built from a limited number of weather stations; better sources for Spain exist now. Daily data
           also give variables that aggregated climatologies hide, such as the interannual variability of
           precipitation, which may matter most for annual species.
           To ask her: which sources (and their licences and access), and which derived variables. Then:
           map-layer records for them, and perhaps a tool that derives variables from daily series.

## Later

- [ ] **An "ELC variables" Skill?** (Mark, 2026-12-26; **after the holidays**, so as not to keep Elena busy.)
      Gathering the variables and data for an ELC map looks like expert work of its own: which environmental
      factors limit the species (species-specific, and hard to know for most wild species), which data
      sources represent Spain well (not only WorldClim/CHELSA), and which variables to derive from daily data
      (e.g. interannual variability of precipitation, for annual species). A Skill could walk a user through
      those choices before `elc_map` makes the map, as the gap-analysis Skill walks the tools; new tools would
      follow only where the Skill shows a gap (e.g. deriving variables from daily series).
      Nothing to design before we know the real process. Ask Elena in ONE short message, when she is back:
      (1) who chooses the variables in a study like hers, and from what (literature, experts, data)?
      (2) for one species, which method replaces an ELC map, and what does it need?
      (3) which climate sources for Spain, with their access and licences?
      (4) which derived variables matter most, and for which kinds of species?
      (5) would she, or a colleague, review the Skill's guidance before anyone relies on it?
      These cover the open questions for her above (variables, sources, her feedback); merge them then.

- [ ] **Map pages: the outlines of outline layers** (0.7.0 draws ELC maps as pictures, but only colours the
      points of provinces, Natura 2000 sites, vegetation series...). Needs each unit's outline in longitude/
      latitude, simplified: GeoJSON layers are ready; UTM shapefiles need the inverse of `projection.rb`.
- [ ] **Map pages: access barriers**, once the biologists say which they check (Mark, 2026-12-25: "when we
      have that information, we can add it"). Candidates: Catastro parcels (WMS), Natura 2000 and other
      protected areas, public forests (Montes de Utilidad Pública). Browser-loaded from the publishers, like
      the IGN layers; check each service's terms first.
- [ ] **Map pages in the field** (Mark: "probably a field representation is going to be important"). 0.7.0
      has GPX/KML waypoints, "Where am I?" and a phone layout; where there is no signal, the page itself
      would need to work offline (cached tiles), or a printable sheet of the chosen gaps.
      **Decision deferred by Mark (2026-12-25).** Today the page needs internet the whole time: the IGN/OSM
      tiles load live, and so do data.json and units.png. "Save page" keeps none of it. Pre-fetching tiles
      for a whole study area is gigabytes, and OSM's tile policy forbids bulk downloads. The GPX/KML work
      offline in apps that keep maps (IGN "Mapas de España", OsmAnd, Organic Maps, Locus), but they hold
      **points only, not the coloured units** ("Unit with points is very important!").
      Candidate: a **field pack** of the gap units, laid over an offline background the app has already
      downloaded. Possible formats: KMZ with the units as a GroundOverlay image (Locus, Google Earth),
      GeoTIFF/GeoPDF (Avenza), GeoPackage (QField).
      Ask the biologists first:
      (1) What do they carry (Android, iPhone, tablet, handheld GPS)?
      (2) Do they already use a mapping app, perhaps one the institute or region asks for?
      (3) At the sites, is there no signal at all, or only patchy signal? With patchy signal, caching the
      page the night before may be enough; with none, the field pack is needed.
- [x] **A DCAT record for the map pages** (0.8.0, 2026-12-26: `GET /mcp/maps?key=<key>` answers with the page's
      address; record `map_page` in germplasm-net-tools; class `flair:Map_page`. Deployed, harvested and run from
      the VP the same day), as every function is a data service (own address, description,
      DCAT record and `dct:type`): `/mcp/maps/<key>` is a web page, not a tool. **Decided by Mark
      (2026-12-26):** one `dcat:DataService` in `Germplasm-NET/germplasm-net-tools` with a one-line OpenAPI
      description; its type a new FLAIR-GG Application Ontology class (`Map_page`) under EDAM "Visualisation"
      (operation_0337), not under `MCP_tool`; listed in the VP's service menu ("who knows if they might have
      a key"). Open: the VP calls services server-side with query parameters and shows what comes back, so
      neither the path form `/mcp/maps/{key}` nor a POST would open the page for a VP user. Proposed: a GET
      `/mcp/maps?key=<key>` that answers with the page's address (JSON), as the record's endpoint.
- [x] **The index's liveness check makes the default ELC map** (found 2026-12-26; fixed in 0.8.1: a GET with no
      query string answers "no_parameters" at once, `Mcp::Tool.bare_get`). The Lean FDP Index checks a
      GET-only data service with a plain GET to its `dcat:endpointURL`, no parameters, 15 s timeout. For
      `elc_map`, no parameters means "make the default map": after each restart (the snapshot index below is
      in memory) the first harvest of germplasm-net-tools starts a map of minutes and ~450 MB, and the
      catalogue is "accepted_with_warning" (elc_map "dead") until it is done. Seen after the 0.8.0 deploy;
      a second harvest was clean. Keeping the snapshot index (next item) fixes all but the very first time;
      a REST GET with no query string could also answer "running"/"done" without starting a map.
- [x] **Keep the snapshot index across restarts** (found 2026-12-25; done in 0.8.2: `snapshot-index.json` on the
      cache volume, read back at the first use after a start). `SnapshotCache` holds in memory which
      call made which saved snapshot, so every redeploy forgets it: after the 0.6.1 deploy, a repeat of
      `elc_map {}` made the default map again on vps80 (about 4 minutes, ~450 MB) instead of reusing the
      one from that morning. Saved files still open by their keys; only the reuse of identical calls is
      lost. Write the index (call key, snapshot key, made_at) to the existing cache volume and reload it at
      start, dropping entries past each tool's window. No new container. Matters most for `elc_map`
      (30-day window, minutes of server time per map).

- [x] **Keep MCP answers small** (Mark, 2026-12-25): done in 0.2.6. Every answer stays under about 12,000
      tokens (`core/answer_budget.rb`; README, "Answer size, and what it costs"); the bank tools save their
      complete results and answer with a summary and the first rows; the search tools cap their lists.
      Slice 2's point sets now pass between tools as keys (0.3.0).
- [x] **A publisher that never answers costs 2 minutes** (found 2026-12-25): fixed in 0.2.6, a 10 s open
      timeout.
- [x] **The live map-layer cache was empty after each deploy** (2026-12-25): the compose file on vps80 (kept by
      hand, with no git checkout) never got the `germplasm-net-map-layers` volume lines added in 0.2.0, so the
      copies lived inside the container and went with it. Mark added them; after a forced recreate, a copy
      downloaded before it was still used (same "retrieved" time).
- [x] **Errors from a tool's REST address were hidden by Cloudflare** (found 2026-12-25): fixed in 0.2.5
      (503, which Cloudflare passes through), with VP 0.4.13, whose form showed no service error at all
      before (a failing provider made the whole run a 500 page).
- **Not to do: cache publishers' data to ride out their outages** (Mark, 2026-12-25): republishing risk,
  and licence changes nobody would check. (The fetcher's working copy of a file, rechecked with the
  publisher every 24 hours, is a separate question: see HANDOFF.md, 2026-12-25.)
- [ ] **A second distribution for each layer whose only source is a web service** (Mark, 2026-12-25), so
      `assign_units` can fall back to the publisher's file when the service is down. For the provenance
      regions none was found on MITECO's or IEPNB's pages (only PDFs); datos.gob.es was in maintenance on
      2026-12-25: search it again.
- [ ] **Trivy scan of the final released image** (Mark, 2026-12-25): skipped on the short-lived releases of
      development ("images that last only an hour"); scan the version that settles, with the VP and Lean
      FDP Index images (FLAIR-GG `TODO.md`). Live on 2026-12-26: MCP 0.8.2, VP 0.4.17. The last scan was of
      0.2.4: gems clean; 52 high/critical Debian findings, none with a fix yet.
- [x] **Every tool a data service of its own** (Mark, 2026-12-24: "the objective is MODULARITY"). Done: all
      eleven tools, and the map pages (0.8.0), have records, all accepted by the index on 2026-12-26.
      Records in `Germplasm-NET/germplasm-net-tools` (<https://germplasm-net.github.io/germplasm-net-tools/>),
      registered 2026-12-24 (all accepted, no warnings): one `dcat:DataService` per tool, its own
      `dcterms:type` (FLAIR-GG Application Ontology, under `MCP_tool`), and from 0.2.1 its own address
      (`/mcp/tools/<name>`) and OpenAPI document; `flair:mcpServer` and `flair:mcpToolName` say how AI agents
      reach the same function. Remaining:
  - [x] 0.2.1 deployed 2026-12-24 (by Mark); records and OpenAPI documents pushed and re-registered: all
        accepted, no warnings. The live VP builds one form field per argument (checked on collection_timing).
  - Put aside (Mark, 2026-12-25: "very complicated, and maybe not worth the effort"): asking crawlers to
    stay out of `/mcp/tools/`. The answers already send `X-Robots-Tag: noindex, nofollow` (no indexing),
    and a GET without arguments only gets a 400 (or, for `elc_map`, a short "no_parameters" answer, 0.8.1).
    What we found: the VP host has no robots.txt of its own
    (Cloudflare's managed one is served, and it would prepend to one from the origin); a WAF rule on
    `cf.client.bot` appears to need Enterprise Bot Management. Also put aside the same day: "moved"
    redirects from the shut-down FDP hosts (`index.` and the five banks answer 503). A redirect there must
    spare `/api-local/` and `/repositories/`, which the VP still uses on each bank host.
  - [ ] Perhaps serve each tool's OpenAPI document from its own address (`/mcp/tools/<name>/openapi.json`),
        so it can never drift from the server; the record would point there.
  - Standing rule, not a task: at every release, regenerate the OpenAPI documents there
    (`bin/write_tool_openapi.rb`); a new tool needs a new ontology class and a new record.
  - [ ] The VP homepage's service list grows with every function (FLAIR-GG `TODO.md`, for the redesign).
- [x] **Vocabulary IRIs on w3id.org.** PR <https://github.com/perma-id/w3id.org/pull/7657> was merged
      (2026-12-25); `https://w3id.org/germplasm-net/vocab/<name>` redirects (303) to
      `https://wilkinsonlab.github.io/germplasm.net/vocab/<name>.ttl`. The `gnl:` namespace switched to
      `https://w3id.org/germplasm-net/vocab/map-layers#` in 0.2.4.
  - [x] After deploying 0.2.4 (2026-12-25): layer records pushed and re-registered; the index holds all
        8 under the new namespace and none under the old one.
  - [x] The FLAIR-GG Application Ontology's PR (<https://github.com/perma-id/w3id.org/pull/7658>): merged
        2026-12-25; `https://w3id.org/flair-gg-app/...` redirects (303) to the ontology on GitHub Pages.
- New sources: IEPNB, and MITECO maps and data. (Map layers: under way since 2026-12-24, see
  `map_layers/`.)
- **A shared Ruby gem instead of copied modules** (Mark, 2026-12-24: "I want the two projects to be
  largely independent in the end"). The SPARQL helper (`core/sparql.rb`), and perhaps `core/http.rb` and
  the nanopub writer, exist in similar forms in the FLAIR-GG VP. A small gem would let both projects use
  one tested copy without either depending on the other's code. Worth it once a third project needs
  them, or once the copies start to drift. The same goes for the GRLC annotation-parser library idea.
- **A pure-Ruby geodata gem?** (Mark, 2026-12-24.) `rubyzip` and `dbf` are reused. Hand-written, because
  nothing suitable exists (see HANDOFF.md, "Gems"): the streaming `.shp` reader, projecting points (UTM by
  the Krüger series) and the point index with edge strips. If another project needs them, they could
  become a small gem.
- [x] **Ruby 3.4 on the development machine** (2026-12-26): rvm's Ruby 3.4.13 is the default, the gems are
  installed, and the specs and rubocop run locally (416 examples, the same as in a fresh `ruby:3.4-slim`
  container).
- **Precipitation map: where did the notebook's file come from?** Alberto's notebook reads a grid,
  `shapefiles/P/p/w001001.adf` (ArcInfo binary grid), with no download address. Mark is asking Alberto
  (2026-12-24; no answer yet, holidays). Meanwhile MITECO's mean annual precipitation is registered and works
  (0.5.0: a value in mm per point). Then: a layer record for the notebook's file, if it differs, and a
  download line in the notebook's section 6b. (See also Elena's point on climate sources, above.)
- **Declare UTF-8 when saving to the LDP** (`text/csv; charset=utf-8`, and the same for JSON and TriG),
  if Virtuoso's DAV keeps the parameter: check on a test folder, not the production one. Without it,
  clients guess, and Python's `requests` guesses Latin-1 (found 2026-12-24 in the gap-analysis notebook).
- [x] **Cherry on top of the gap analysis** (Mark, 2026-12-24): done in 0.3.0. `unit_coverage` gives each
  gap the centre of its occurrences, and the Skill's last step passes it to `collection_timing`.
- [x] **Try the Skill in Claude**: done in Claude.ai (2026-12-25, maps included) and in Hermes (2026-12-26).
- **GBIF citation for publications: deferred** (Mark, 2026-12-26: "If our users ask for it, we can add it
  later"). `occurrence_points` cites the search (GBIF.org, date, query). A DOI needs a GBIF account (Mark has
  one) and either a GBIF download or a registered "derived dataset" (the dataset keys and counts, which
  `occurrence_points` already has). Open then: whose account, credentials in the server's environment on
  vps80, and only on request ("make this citable"), since each DOI is permanent.
- [ ] **Which GBIF records count as "wild"?** `occurrence_points` keeps every kind, as Alberto's notebook
  does, and counts them by kind (Papaver rhoeas: 4 living specimens and 2 material samples of 9,110). Ask
  Alberto whether living specimens (botanic gardens, banks) should be left out.
- [ ] **Move the older savers onto `core/saved_result.rb`** (`FlairGg::Publication`,
  `MapLayers::Publication`, `GermplasmBankUtilities::Publication`), which repeat its work.
- [x] **Nanopublications for the other tools**: every tool that saves its results writes one with them
  (`species_location`, `iucn_endangerment_status`, `collection_timing`, `occurrence_points`, `assign_units`,
  `unit_coverage`, `elc_map`). The four read-only search tools save nothing. (The VP-wide nanopubs are a
  FLAIR-GG task.)
- **Uptime monitoring, as a service of its own** (Mark, 2026-12-25): for every Germplasm.NET data service
  (bank services, map-layer publishers, the tools), not only the MCPs. Separately: one tool per registered
  service.
- **Replace the stop-gap licences in the map-layer records** (agreed by Mark, 2026-12-24, as an exception
  for this project only). In Germplasm-NET/germplasm-net-map-layers, the records marked
  `skos:editorialNote` assume CC BY 4.0 because MITECO's own records state no licence (vegetation series,
  provenance regions, IEPNB WFS). Mark is writing to MITECO, offering our help. When they publish their
  own licence, contact and citation, use theirs and drop the notes.

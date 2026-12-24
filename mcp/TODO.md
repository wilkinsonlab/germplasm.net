# TODO: Germplasm.NET MCP server

State on 2026-12-24: 0.2.0 is LIVE on vps80 (deployed by Mark on 2026-12-24; tag `mcp-v0.2.0`, image
`markw/germplasm-net-mcp:0.2.0`), from the VP's docker-compose file. `https://vp.linkeddata.systems/mcp`
serves eight tools: `wfo_name_match`, `keyword_search`, `species_location`, `iucn_endangerment_status`,
`sparql_query`, `collection_timing`, `map_layers` and `assign_units`. A Claude.ai connector ("Germplasm
MCPs") uses it. The VP still serves its own copies of the first six. The notebook copy ran against the live
server the same day with the same results as Alberto's geopandas join.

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

- [ ] **Hermes.** Register the server under a short name. Decide whether to set `MCP_TOKEN` (Hermes can
      send a bearer token; Claude.ai connectors cannot). Then `/reload-mcp`, and tell SOUL.md to use these
      tools before web search. Hermes notes:
      `~/.claude/projects/-home-osboxes-CODE-CBGP-Databases/memory/reference_hermes_deployment.md`.
- [x] **Claude.ai connector**: "Germplasm MCPs", open endpoint.
- [x] **Confirmation prompts.** `collection_timing` is marked as not read-only, because it saves files, yet
      Claude.ai runs it without asking for confirmation. Mark wants exactly that, for now (2026-12-24).

## Afterwards

- [x] ~~**Alberto's notebooks.**~~ Settled by sharing the VP's LDP folder: keys from this server open at
      the same `.../DAV/home/LDP/FLAIR/{}` address the notebooks already use. (The notebooks' old host name,
      `bgv.cbgp.upm.es`, is a separate question.)
- [ ] **Retire the VP's copies** of the tools once this server is live and wired in. Do it one tool at a
      time, on a branch, and keep the VP stable: Alberto relies on it for his thesis.

## Open decisions (Mark)

- [ ] **Tool names.** Prefix them by source as the server grows (e.g. `flair_gg_keyword_search`), or
      keep the VP's names?
- [ ] **WFO.** Since about 2026-12-21, World Flora Online answers automated clients with a Cloudflare
      challenge (HTTP 403), so `wfo_name_match` cannot work. One option is to email Roger Hyam asking WFO
      to let our User-Agent through: both servers send `germplasm-net-mcp` and
      `https://github.com/wilkinsonlab/germplasm.net`, and both run on vps80. Hosting the WFO list
      ourselves, or staying on the public API, is still being discussed with Alberto; leave it open.
      Expect it to take a couple of weeks, over Christmas (Mark, 2026-12-24).

## Later

- [ ] **The MCP server as a DCAT data service** (Mark, 2026-12-24). Publish a `dcat:DataService` record
      for the server, in a Lean FDP, and register it with the index, so that agents and people can discover
      it the same way they discover the banks and the map layers. Sketch:
  - `dcat:endpointURL` `https://vp.linkeddata.systems/mcp`.
  - `dct:conformsTo` the MCP specification version the server implements. That is DCAT's usual way to
    name a protocol.
  - `dct:type`: a new concept, "MCP server", defined in a vocabulary of ours. It would go in a new file under
    `../vocab/` (e.g. `services.ttl`), which the w3id rule above already covers. Being light OWL/SKOS, it
    should say how it relates to `dct:conformsTo`.
  - `dcat:servesDataset`: the datasets the tools read (the bank datasets, the map layers), so that "which
    services answer questions over dataset X" works.
  - `dcat:endpointDescription`: something a program can read. MCP has no static description document, so
    perhaps a published copy of `tools/list`.
  - Open questions:
    - One record for the server, or also one per tool? Tools share one endpoint, so a per-tool record would
      need a property naming the tool.
    - Is "MCP server" germplasm-specific? It isn't, so does the concept belong in a more general namespace
      of ours?
    - Does a vocabulary for this already exist that we could reuse? Check the official MCP Registry's
      `server.json` metadata, and DCAT-AP's service-type guidance.
    - Which Lean FDP holds the record?
    - The index's Level 2 data-service conditions (warnings) apply to the record.
- [ ] **Vocabulary IRIs on w3id.org.** PR <https://github.com/perma-id/w3id.org/pull/7657> (opened
      2026-12-24) asks for `https://w3id.org/germplasm-net/vocab/<name>`, redirecting (303) to
      `https://wilkinsonlab.github.io/germplasm.net/vocab/<name>.ttl`. Expect it to take a while over
      Christmas. Once it is merged and resolves, change the `gnl:` namespace from
      `https://wilkinsonlab.github.io/germplasm.net/vocab/map-layers#` to
      `https://w3id.org/germplasm-net/vocab/map-layers#` in `../vocab/map-layers.ttl`,
      `map_layers/catalog_queries.rb`, the spec fixtures and the layer records in
      `Germplasm-NET/germplasm-net-map-layers`, all together; then re-register the records with the index,
      and release.
- New sources: IEPNB, and MITECO maps and data. (Map layers: under way since 2026-12-24, see
  `map_layers/`.)
- **A shared Ruby gem instead of copied modules** (Mark, 2026-12-24: "I want the two projects to be
  largely independent in the end"). The SPARQL helper (`core/sparql.rb`), and perhaps `core/http.rb` and
  the nanopub writer, exist in similar forms in the FLAIR-GG VP. A small gem would let both projects use
  one tested copy without either depending on the other's code. Worth it once a third project needs
  them, or once the copies start to drift. The same goes for the GRLC annotation-parser library idea.
- **A pure-Ruby geodata gem?** (Mark, 2026-12-24.) Mostly answered by the RubyGems scan of the same day
  (see HANDOFF.md, "Gems"): `rubyzip`, `dbf` and `rgeo`/`rgeo-shapefile` already cover zip, dbf and
  shapefiles, so we reuse them. What may remain hand-written is projecting points (no pure-Ruby projection
  gem exists) and the grid index; if those grow, or another project needs them, offer them as a gem, or
  upstream to `rgeo`.
- **Precipitation map: where did the notebook's file come from?** Alberto's notebook reads a grid,
  `shapefiles/P/p/w001001.adf` (ArcInfo binary grid), with no download address. Mark is asking Alberto
  (2026-12-24). Then: a layer record for it in Germplasm-NET/germplasm-net-map-layers (or use the MITECO WMS
  already registered), and a download line in the notebook's section 6b.
- **Declare UTF-8 when saving to the LDP** (`text/csv; charset=utf-8`, and the same for JSON and TriG),
  if Virtuoso's DAV keeps the parameter: check on a test folder, not the production one. Without it,
  clients guess, and Python's `requests` guesses Latin-1 (found 2026-12-24 in the gap-analysis notebook).
- **Cherry on top of the gap analysis** (Mark, 2026-12-24): the released `collection_timing` tool answers
  the question that follows a gap analysis, *when* to collect in each uncovered unit. Point to it in the
  Skill's final step and in its documentation, once the gap-analysis tools give named gaps.
- Nanopublications for the other tools (today only `collection_timing` writes one).
- A data-service health check (is each bank's service alive?), and one tool per registered service.
- **Replace the stop-gap licences in the map-layer records** (agreed by Mark, 2026-12-24, as an exception
  for this project only). In Germplasm-NET/germplasm-net-map-layers, the records marked
  `skos:editorialNote` assume CC BY 4.0 because MITECO's own records state no licence (vegetation series,
  provenance regions, IEPNB WFS). Mark is writing to MITECO, offering our help. When they publish their
  own licence, contact and citation, use theirs and drop the notes.

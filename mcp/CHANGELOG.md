# Changelog

All notable changes to the Germplasm.NET MCP server. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-21 (not released)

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

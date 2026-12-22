# TODO: Germplasm.NET MCP server

State on 2026-12-21: version 0.1.0, not released. `main` is pushed (`b5f0baf`).
All of the FLAIR-GG VP's MCP tools now live here: `wfo_name_match`, `keyword_search`, `species_location`,
`iucn_endangerment_status`, `sparql_query` and `collection_timing`. 117 specs pass and rubocop is clean.
The VP still serves its own copies of these tools.

## Before it can go live

- [ ] **LDP account (Mark).** Create this server's own account on the Virtuoso LDP, and a publicly
      readable folder (the default is `/DAV/home/<LDP_USERNAME>/`). Then fill in `LDP_HOST`,
      `LDP_USERNAME`, `LDP_PASSWORD` and, if needed, `LDP_FOLDER` in `.env`. Until then, `collection_timing`
      answers but saves no files.
- [ ] **Check that the files can be read publicly.** Once the account exists, run `collection_timing` once
      and open the `.csv`, `.json` and `.trig` links without logging in.
- [ ] **Public address.** `PUBLIC_URL=https://simple-chat.linkeddata.systems` assumes this server sits at
      the root of that host. If the proxy serves it under a path, add the path. Chart links are built from
      this setting.
- [x] ~~**FDP Index token on vps80.**~~ Not needed since 2026-12-22: FLAIR-GG moved to the Lean FDP Index
      (`https://germplasm.linkeddata.systems/sparql`, open), and the old index is switched off.
- [ ] **Deploy on vps80.**
  - Build and push `markw/germplasm-net-mcp:0.1.0` (151 MB, `ruby:3.2-slim`, runs as non-root), and
    scan it with Trivy.
  - `docker compose up -d`. The server listens on 127.0.0.1:4568.
  - Route `/mcp` and `/charts/` through the reverse proxy over HTTPS.
  - Check memory use first: on vps80, RAM is the limit, not disk.
- [ ] **Release.** Date the 0.1.0 entry in `CHANGELOG.md` and tag it.

## Wiring it into the agents

- [ ] **Hermes.** Register the server under a short name. Decide whether to set `MCP_TOKEN` (Hermes can
      send a bearer token; Claude.ai connectors cannot). Then `/reload-mcp`, and tell SOUL.md to use these
      tools before web search. Hermes notes:
      `~/.claude/projects/-home-osboxes-CODE-CBGP-Databases/memory/reference_hermes_deployment.md`.
- [ ] **Claude.ai connector**, if wanted (needs an open endpoint: `MCP_TOKEN` left empty).
- [ ] **Confirmation prompts.** `collection_timing` is marked as not read-only, because it saves files.
      Check whether Hermes or Claude now ask for confirmation before each call, and decide if that is
      acceptable.

## Afterwards

- [ ] **Alberto's notebooks.** The FLAIR-GG-Analytics notebooks build links from a key with
      `https://bgv.cbgp.upm.es/DAV/home/LDP/FLAIR/{}`, which is the VP's folder on an old host name.
      Keys from this server are in its own folder, so the notebooks need its base URL, or need to try both.
      The tool's "Notebook key" line names the folder.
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

## Later

- New sources: IEPNB, and MITECO maps and data.
- Nanopublications for the other tools (today only `collection_timing` writes one).
- A data-service health check (is each bank's service alive?), and one tool per registered service.

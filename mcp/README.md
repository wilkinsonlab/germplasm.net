# Germplasm.NET MCP server

An [MCP](https://modelcontextprotocol.io) server that lets AI agents (Claude, Hermes, and others) answer
questions about plant genetic resources and their conservation: germplasm banks, plant names, where and
when species are found, and their conservation status.

The FLAIR-GG Virtual Platform is one of its data sources, alongside public services such as World Flora
Online, GBIF and iNaturalist, with Spanish sources (IEPNB, MITECO) to come. It talks to each of them
over its public API, so it can be deployed separately from any of them.

Status: **0.1.0, not yet released.** The FLAIR-GG VP's own MCP tools are being moved here, one source at a
time. Until that is finished, the VP keeps serving its own copies.
`collection_timing` comes next, into its own folder `germplasm_bank_utilities/`.

## Tools

| Tool | What it does | Folder (source) |
|---|---|---|
| `wfo_name_match` | Maps plant names (or WFO IDs) to World Flora Online taxa, with a confidence per name | `wfo/` (World Flora Online) |
| `keyword_search` | Finds FLAIR-GG catalogs, datasets and data services by keyword | `flair_gg/` (FLAIR-GG VP) |
| `species_location` | Collecting-site coordinates of a species' samples in every FLAIR-GG bank, converted to decimal degrees | `flair_gg/` (the banks) |
| `iucn_endangerment_status` | The IUCN categories every FLAIR-GG bank lists for its species | `flair_gg/` (the banks) |
| `sparql_query` | Read-only SPARQL over the FDP Index. Offered only when `FLAIR_GG_INDEX_TOKEN` is set | `flair_gg/` (FDP Index) |

`GET /` lists the tools with their one-line summaries.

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
| `FLAIR_GG_VP_URL`, `FLAIR_GG_INDEX_SPARQL` | Optional. The FLAIR-GG VP and FDP Index SPARQL addresses. The defaults are the public FLAIR-GG network. |
| `FLAIR_GG_INDEX_TOKEN` | An FDP Index API token for this server. Without it, `sparql_query` is not offered. |

## Developing

Ruby 3.2. Tests use WebMock, so they never reach the real services.

```
bundle install
bundle exec rspec
bundle exec rubocop
```

Layout: one folder per data source, plus `core/`.

```
core/        the MCP protocol, the Tool base class, the server instructions, the HTTP helper
wfo/         World Flora Online: client.rb + its tool
flair_gg/    FLAIR-GG: client.rb (VP API, banks, FDP Index) + its tools and helpers
spec/        the same folders
```

- `core/` holds the MCP protocol (JSON-RPC written by hand, no SDK) and the `Mcp::Tool` base class.
  It is adapted from the CBGP-Databases project, and nothing in it knows a data source.
  `core/http.rb` sends JSON over HTTP using Ruby's own `Net::HTTP`. It separates "the service did not
  answer" (`Http::Unavailable`) from "it answered badly" (`Http::Error`).
- **In a source folder**, `client.rb` talks to that source and knows nothing about MCP. Each of the
  other files is either a tool or a helper the tools share (e.g. `flair_gg/coordinate_parser.rb`). A tool declares a `summary` (one line, at most 140 characters, always shown
  first), a `description`, and parameters whose guidance goes in their JSON schema. It turns the
  client's errors into messages the agent can act on, and registers itself when its file loads.
  `spec/core/tool_descriptions_spec.rb` checks these rules for every tool.
- **To add a source**, make its folder and add its name to `SOURCES` in `germplasm_net.rb`. Folder
  names use underscores (`flair_gg`), because Ruby ties them to module names (`FlairGg`).

The Docker image has two stages: compilers stay in the build stage, and the image runs as a non-root
user. It uses the same `ruby:3.2-slim` base as the FLAIR-GG VP image.

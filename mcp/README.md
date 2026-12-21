# Germplasm.NET MCP server

An [MCP](https://modelcontextprotocol.io) server that lets AI agents (Claude, Hermes, and others) answer
questions about plant genetic resources and their conservation: germplasm banks, plant names, where and
when species are found, and their conservation status.

The FLAIR-GG Virtual Platform is one of its data sources, alongside public services such as World Flora
Online, GBIF and iNaturalist, with Spanish sources (IEPNB, MITECO) to come. It talks to each of them
over its public API, so it can be deployed separately from any of them.

Status: **0.1.0, first slice.** One tool so far (`wfo_name_match`). The FLAIR-GG VP's own MCP tools are
being moved here one by one. Until that is finished, the VP keeps serving its own copies.

## Tools

| Tool | What it does | Source |
|---|---|---|
| `wfo_name_match` | Maps plant names (or WFO IDs) to World Flora Online taxa, with a confidence per name | World Flora Online |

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

## Developing

Ruby 3.2. Tests use WebMock, so they never reach the real services.

```
bundle install
bundle exec rspec
bundle exec rubocop
```

Layout:

- `lib/mcp/`: the MCP protocol (JSON-RPC written by hand, no SDK), the `Mcp::Tool` base class and the
  server instructions. The protocol code is adapted from the CBGP-Databases project; nothing in it
  knows a data source.
- `lib/mcp/tools/`: one file per tool. A tool declares a `summary` (one line, at most 140 characters,
  always shown first), a `description`, and parameters whose guidance goes in their JSON schema. It is
  registered when its file loads. `spec/tool_descriptions_spec.rb` checks these rules for every tool.
- `lib/sources/`: one client per data source. Sources know nothing about MCP: a tool turns their
  errors into messages the agent can act on.
- `lib/http.rb`: JSON over HTTP on Ruby's own `Net::HTTP`. It separates "the service did not answer"
  (`Http::Unavailable`) from "it answered badly" (`Http::Error`).

The Docker image has two stages: compilers stay in the build stage, and the image runs as a non-root
user. It uses the same `ruby:3.2-slim` base as the FLAIR-GG VP image.

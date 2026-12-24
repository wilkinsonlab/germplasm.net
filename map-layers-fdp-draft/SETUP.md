# Setting up the map-layers Lean FDP

This folder is the content of the Lean FDP **`wilkinsonlab/germplasm-net-map-layers`**, prepared
2026-12-24, laid out as in that repository. Once the repository exists and is harvested, it becomes
the only copy: delete this folder and point the specs at a copy of its `catalog.ttl`.

## Steps (on GitHub)

1. Create `wilkinsonlab/germplasm-net-map-layers` from the FDP ecosystem template
   (`FLAIR-GG/fdp-ecosystem-template`, "Use this template"), as for the banks.
2. Replace two files with the ones here:
   - `fdp/catalogs/catalog.ttl`: the layer records (7 datasets, 1 dataset series, 9 distributions,
     2 data services);
   - `fdp/index/catalog.ttl`: the FDP root, with the template's XXX placeholders filled in.
3. In `fdp.config.json`, set:

   ```json
   "name": "Germplasm.NET map layers",
   "headline": "Maps for *germplasm* gap and loss analyses",
   "description": "DCAT records of the maps that the Germplasm.NET MCP tools place points in: administrative units, protected sites, vegetation series, provenance regions, climate. Every record points at the publisher's own file or service.",
   "keywords": ["FAIR Data Point", "Germplasm.NET", "map layers", "gap analysis", "DCAT"],
   "maintainer": { "name": "Mark Wilkinson", "github": "markwilkinson", "orcid": "0000-0001-6960-357X" }
   ```

4. Turn on GitHub Pages (GitHub Actions) and let the first deploy run. `baseIri` must stay
   `https://raw.githubusercontent.com/wilkinsonlab/germplasm-net-map-layers/main/fdp/`: every IRI in
   these files, and the specs in `mcp/`, use it.
5. Register the FDP with the Germplasm.NET FDP Index (`germplasm.linkeddata.systems`), as for the
   banks.

Then `map_layers` on the deployed MCP server should list 6 layers: the vegetation series appears once,
as the parent of its two parts.

## Checked

- `python3 scripts/validate.py` in a copy of the template, with PyShEx installed: "no problems found"
  (2026-12-24), including the ShEx shapes.
- The MCP specs run the catalogue's real SPARQL queries against `fdp/catalogs/catalog.ttl`.

## Choices worth knowing

- **The vegetation parent is a `dcat:DatasetSeries` only, listed with `dcat:resource`.** The template's
  shapes require every `dcat:Dataset` to have a distribution, and a series has none of its own. Its
  parts say `dcat:inSeries`; the parent also lists `dct:hasPart`. (The template could learn about
  DCAT 3 dataset series later.)
- **The vocabulary stays in germplasm.net** (`vocab/map-layers.ttl`, served by that repository's GitHub
  Pages), next to the tools that use it.
- **Every distribution** has the template's access method (`bulk-download` for files, `rest-api` for the
  WFS and WMS), a "How to get it:" recipe, and an access URL. Facts in the recipes were checked on
  2026-12-24 (sizes; the IEPNB WFS answering HTTP 503 all day).

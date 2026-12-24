# Gap analysis, step by step with the Germplasm.NET MCP tools

`gap_analysis_Papaver_rhoeas.ipynb` is a copy of **Alberto Cámara's** notebook
[`coordinates_by_species_Papaver_rhoeas.ipynb`](https://github.com/Acb897/FLAIR-GG-Ecology-Paper-Filtering-Jupyter-Notebook/blob/bbe1ddf1f12b369d8f2a4bb429c546d61ff49e6c/coordinates_by_species_Papaver_rhoeas.ipynb)
(version 2.0). It compares where a species grows wild (GBIF) with where the FLAIR-GG germplasm banks
collected it, unit by unit: provinces, municipalities, Natura 2000 sites, potential vegetation series,
provenance regions and precipitation.

His code is being replaced, one step at a time, with calls to the Germplasm.NET MCP tools
(see [`../../mcp/`](../../mcp/)). Each replaced cell of his stays in the notebook as a raw cell marked
`ORIGINAL`, next to its replacement, and the notebook's first cell has a progress table. Git history
shows the evolution.

## Running it

It is an ordinary Jupyter notebook (Python 3), unlike the original, which ran in JupyterLite.

```
pip install -r requirements.txt     # or run the notebook's own %pip cell
jupyter lab gap_analysis_Papaver_rhoeas.ipynb
```

Section 6b downloads the map files from their publishers (GADM, MITECO) into `shapefiles/`, which git
ignores: the files keep their publishers' licences, and GADM's may not be redistributed. The
precipitation grid has no download address yet (see section 6b).

The MCP tools are called at `https://vp.linkeddata.systems/mcp`; change `MCP_URL` in section 2b to use
another Germplasm.NET MCP server.

## Changes from the original, so far

- Runs in plain Jupyter: ordinary `%pip` installs, and GBIF is fetched with `requests` instead of
  Pyodide's `pyfetch`.
- Sections 3-5: the germplasm points come from the `species_location` tool.
- Section 6b (new): map files downloaded from their publishers.
- Section 14.2b (new): provinces assigned by `map_layers` + `assign_units`, compared with his result.
- Section 17 (new): reads the nanopublications the tools saved, and prints a citation for each map used.

## Licence

The original notebook is MIT-licensed:

> MIT License
>
> Copyright (c) 2026 Alberto Cámara
>
> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
> associated documentation files (the "Software"), to deal in the Software without restriction,
> including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense,
> and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so,
> subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or substantial
> portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT
> LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN
> NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
> WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
> SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

The changes made here are under the repository's own MIT licence ([`../../LICENSE`](../../LICENSE)).

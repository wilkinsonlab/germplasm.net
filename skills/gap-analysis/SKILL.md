---
name: gap-analysis
description: Ex situ conservation gap analysis of a plant species with the Germplasm.NET MCP tools - which areas (provinces, municipalities, protected sites, provenance regions, ecogeographic (ELC) categories...) where the species grows wild hold no germplasm bank accession. Use when someone asks where a species' gaps are, how well the banks cover it, or where to collect it next.
---

# Gap analysis with the Germplasm.NET tools

A gap analysis compares where a species grows wild (GBIF occurrences) with where the germplasm banks
collected it (accessions), area by area. **Coverage** is the share of areas with wild occurrences that also
hold at least one accession; the **gaps** are the areas with occurrences and no accession: the
collecting priorities.

The tools do the counting on the server. You pass **keys** from one tool to the next, never points or rows:
the answers are kept short, so the rows you see are often only the first ones.

## Ask first (only what is missing)

1. **The species**: a scientific name, e.g. "Papaver rhoeas".
2. **The area** to analyse: one or more countries, regions or provinces, e.g. "Comunidad de Madrid".
3. **The kind of area** to count in: province, municipality, protected site, provenance region, or
   ecogeographic category (an ELC map: environments rather than places; see below)... If the user has no
   preference, start with provinces, then offer the others.

## Steps

1. `occurrence_points` with the species and `areas` → keep `files.key` (call it OCC). Read the summary:
   how many GBIF records, and `capped` (then say the analysis covers only part of them).
2. `species_location` with the species → keep `files.key` (call it ACC). Note which banks answered and
   which failed.
3. `map_layers` with words for the kind of area (e.g. "province") and a bounding box around the area →
   choose one layer with `usable: true`; keep its `layer` identifier. A layer with `usable: false` cannot
   be used yet: say so, with its `not_usable_because`, and offer a usable kind of area instead. A layer
   whose `gives` is "a value per point" (e.g. mean annual precipitation) has no units: follow "Value
   layers" below instead of steps 4 to 6.
4. `assign_units` with that layer and `points_key` = OCC → keep `files.key` (call it A_OCC).
5. `assign_units` with the **same** layer and `points_key` = ACC → keep `files.key` (A_ACC). If its notes
   say an alternative layer was used, step 4 must have used it too: check that both answers name the same
   `source.layer`, and if not, run step 4 again with the layer step 5 used.
6. `unit_coverage` with `occurrences_key` = A_OCC and `accessions_key` = A_ACC.
7. Report (below). To compare another kind of area, repeat steps 3 to 6 with another layer: steps 1 and 2
   need not be repeated.

## Ecogeographic (ELC) categories

An ELC map divides an area into categories of similar environment (climate, terrain and soil), as
CAPFITOGEN does. Counting by ELC category asks which *environments* the species grows in but the banks have
not sampled. Instead of step 3:

3. `elc_map`. With no arguments it maps the Peninsula and the Balearics at about 1 km with CAPFITOGEN's
   default variables. For a smaller study area give `include_units` (province names, e.g. ["Madrid",
   "Toledo"]); change the variables only if the user asks. A map takes minutes (about 3 for all of Spain
   at 1 km), longer than one call may last, so it is made in the background:
   - `status` "running": tell the user the map is being made, then call `elc_map` again with **exactly
     the same arguments** (any change starts another map). You need not wait first: each call itself
     waits up to about 50 s for the map, so three or four calls in a row are usually enough.
   - `status` "busy": another map (perhaps another user's) is being made, and the server makes one at a
     time. Tell the user, and call again the same way; it may take a few more calls.
   - `status` "done": keep `files.key` (call it ELC). It is the layer for steps 4 and 5. The same call
     later (within 30 days) returns this map again at once, so a repeated call is cheap.
   Never call another tool with ELC before `status` is "done", and never make up a key.

Then do steps 4 to 6 with `layer` = ELC. Each unit is a category, labelled by its clusters, e.g. "climate 2,
terrain 3, soil 1". To say what a gap's environment is like, use the `legend` of the `elc_map` answer: each
category's mean of each variable (e.g. 14.6 °C mean temperature, 410 mm of rain). Report those numbers; do
not invent names such as "dry lowland" beyond what they show. The map has many categories (about 170 for
Spain at 1 km), so report the gaps with the most occurrences first. Points in a city centre fall in no category
(SoilGrids maps no soil under cities): say how many points `assign_units` placed in none. Acknowledge the map's `sources` (CHELSA,
SoilGrids, IGN, and the area's map) as well as GBIF and the banks.

## Value layers (e.g. precipitation)

Run `assign_units` with the layer on OCC and on ACC, as in steps 4 and 5. Each `summary.values` gives the
spread of the points' values (min, p25, median, p75, max, mean), and `with_value`/`without_value` how many
points have one. `unit_coverage` does not apply. Report the two spreads side by side, with the units the
layer names (e.g. mm), and say plainly where the accessions' range is narrower than the wild one (e.g. no
accession from the driest quarter of the wild sites). Do not invent bands or thresholds: how values should
be grouped for a gap analysis is the study's choice. Each saved CSV has every point's value.

## The report

- **Coverage**: `summary.coverage_percent` (covered units of occurrence units), and the share of
  occurrence points in covered units. Use the numbers `unit_coverage` gives; never count rows yourself.
- **The main gaps**: the first gaps, with their numbers of occurrences. Say how many there are in all
  (`summary.gap_units`) and that the full list is in `files.units_csv`.
- **The map**: give the link `files.map` of `unit_coverage`. It opens a map of the gaps for choosing where
  to collect: units coloured by status, the occurrences and accessions, the area searched outlined, aerial
  photos, and waypoints (GPX/KML) for the field. The gap numbers on the map are the order of the gaps list.
  Do not describe what the map looks like: you have not seen it.
- **Sources, to acknowledge**: the map (title, publisher, licence, from `layer`), GBIF (cite "GBIF.org
  (date) GBIF Occurrence Search", with the `gbif_portal` link), and the banks that answered.
- **Caveats** that apply: GBIF points capped; banks that failed; an alternative map used; occurrences
  are records, not a census (well-visited places have more); accessions without coordinates are left out.
- **Keys**: the `unit_coverage` key, written out in full as "Notebook key", so the analysis can be opened
  in a notebook or cited. Its nanopublication links back to every source.

## Then: when to collect

For the main gaps, offer `collection_timing`: the species, and the gap's `centre` as latitude and longitude
with a `radius_km` that fits the unit (about 30 km for a province, 10 km for a municipality), or, for a
province or community, its name in `places`. It says in which months the species has been found,
flowering or in seed, there: a list of gaps becomes a collecting plan. (It covers Spain only.)

## Example

"Where are the gaps for Papaver rhoeas in Madrid and Castilla-La Mancha, by provenance region?"
→ occurrence_points(species_name "Papaver rhoeas", areas ["Comunidad de Madrid", "Castilla-La Mancha"])
→ species_location(species_name "Papaver rhoeas")
→ map_layers(words "provenance") → the provenance-regions layer
→ assign_units(layer, points_key OCC) and assign_units(layer, points_key ACC)
→ unit_coverage(occurrences_key A_OCC, accessions_key A_ACC)
→ coverage, the main gaps, sources and keys; then offer collection_timing for the first gaps.

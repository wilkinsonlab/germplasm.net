"""Writes the small map-layer files the map_layers specs read.

Run from this folder with any Python 3 (standard library only):
    python3 make_fixtures.py
The zips are made with Python's own zipfile module on purpose: the specs then
test our hand-written zip reader against zips written by another tool.

The layer, in plain numbers (x = longitude, y = latitude):
- "Holey":   the square (0,0)-(10,10) with a square hole (4,4)-(6,6). TIPO A.
- "Islands": one unit made of two squares, (20,0)-(22,2) and (30,0)-(32,2). TIPO B.
- "Overlap": the square (8,8)-(12,12), overlapping Holey's corner. TIPO Z.
- a Point feature, which has no inside and must be ignored.
"""
import json
import zipfile


def square(x0, y0, x1, y1, clockwise=False):
    ring = [[x0, y0], [x1, y0], [x1, y1], [x0, y1], [x0, y0]]
    return ring[::-1] if clockwise else ring


LAYER = {
    "type": "FeatureCollection",
    "features": [
        {"type": "Feature", "properties": {"name": "Holey", "TIPO": "A", "code": 1},
         "geometry": {"type": "Polygon",
                      "coordinates": [square(0, 0, 10, 10), square(4, 4, 6, 6, clockwise=True)]}},
        {"type": "Feature", "properties": {"name": "Islands", "TIPO": "B", "code": 2},
         "geometry": {"type": "MultiPolygon",
                      "coordinates": [[square(20, 0, 22, 2)], [square(30, 0, 32, 2)]]}},
        {"type": "Feature", "properties": {"name": "Overlap", "TIPO": "Z", "code": 3},
         "geometry": {"type": "Polygon", "coordinates": [square(8, 8, 12, 12)]}},
        {"type": "Feature", "properties": {"name": "A point"},
         "geometry": {"type": "Point", "coordinates": [1, 1]}},
    ],
}

with open("squares.geojson", "w") as f:
    json.dump(LAYER, f, indent=1)

# A deflated GeoJSON member inside a folder, a stored text member, and a
# folder entry (which the reader must skip).
with zipfile.ZipFile("squares.json.zip", "w") as z:
    z.writestr(zipfile.ZipInfo("layers/"), "")
    z.write("squares.geojson", "layers/Squares.geojson", compress_type=zipfile.ZIP_DEFLATED)
    z.writestr("README.txt", "Test layer for germplasm.net map_layers specs.\n",
               compress_type=zipfile.ZIP_STORED)

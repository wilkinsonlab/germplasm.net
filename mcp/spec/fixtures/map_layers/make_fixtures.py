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


# ---- Shapefiles (added for slice 1b, 2026-12-25) ---------------------------
# Written here byte by byte from the ESRI and dBase III layouts, standard
# library only, so the specs test our Ruby reader against an independent
# writer.
import os
import struct

UTM30_PRJ = ('PROJCS["ETRS_1989_UTM_Zone_30N",GEOGCS["GCS_ETRS_1989",DATUM["D_ETRS_1989",'
             'SPHEROID["GRS_1980",6378137.0,298.257222101]],PRIMEM["Greenwich",0.0],'
             'UNIT["Degree",0.0174532925199433]],PROJECTION["Transverse_Mercator"],'
             'PARAMETER["False_Easting",500000.0],PARAMETER["False_Northing",0.0],'
             'PARAMETER["Central_Meridian",-3.0],PARAMETER["Scale_Factor",0.9996],'
             'PARAMETER["Latitude_Of_Origin",0.0],UNIT["Meter",1.0]]')
WGS84_PRJ = ('GEOGCS["GCS_WGS_1984",DATUM["D_WGS_1984",SPHEROID["WGS_1984",6378137.0,298.257223563]],'
             'PRIMEM["Greenwich",0.0],UNIT["Degree",0.0174532925199433]]')


def shapefile(shapes, shape_type=5):
    """(.shp bytes, .shx bytes). shapes: per record, None (a null shape), a
    list of rings (polygons; each ring a list of (x, y)) or an (x, y) point."""
    records = []
    for number, shape in enumerate(shapes, 1):
        if shape is None:
            content = struct.pack('<i', 0)
        elif shape_type == 1:
            content = struct.pack('<i2d', 1, *shape)
        else:
            points = [p for ring in shape for p in ring]
            starts, n = [], 0
            for ring in shape:
                starts.append(n)
                n += len(ring)
            content = (struct.pack('<i4d2i', shape_type, min(p[0] for p in points), min(p[1] for p in points),
                                   max(p[0] for p in points), max(p[1] for p in points), len(shape), len(points))
                       + struct.pack('<%di' % len(starts), *starts)
                       + b''.join(struct.pack('<2d', *p) for p in points))
        records.append(struct.pack('>2i', number, len(content) // 2) + content)
    points = [p for s in shapes if s is not None for p in ([s] if shape_type == 1 else [q for r in s for q in r])]
    box = (min(p[0] for p in points), min(p[1] for p in points), max(p[0] for p in points), max(p[1] for p in points))

    def header(length):
        return struct.pack('>7i', 9994, 0, 0, 0, 0, 0, length // 2) + struct.pack('<2i8d', 1000, shape_type, *box, 0, 0, 0, 0)

    body = b''.join(records)
    index, offset = b'', 50
    for record in records:
        index += struct.pack('>2i', offset, (len(record) - 8) // 2)
        offset += len(record) // 2
    return header(100 + len(body)) + body, header(100 + len(index)) + index


def dbf(fields, rows, encoding, code_page_byte=0):
    """dBase III table. fields: [(name, 'C' or 'N', length)]; rows: lists of values."""
    header_length = 32 + 32 * len(fields) + 1
    record_length = 1 + sum(f[2] for f in fields)
    out = struct.pack('<B3BIHH16xBB2x', 3, 126, 12, 25, len(rows), header_length, record_length, 0, code_page_byte)
    for name, kind, length in fields:
        out += struct.pack('<11sc4xBB14x', name.encode('ascii'), kind.encode('ascii'), length, 0)
    out += b'\r'
    for row in rows:
        out += b' '
        for (name, kind, length), value in zip(fields, row):
            text = str(value).encode(encoding)
            out += text.ljust(length, b' ') if kind == 'C' else text.rjust(length, b' ')
    return out + b'\x1a'


def utm(x, y):
    """The squares' plain numbers as kilometres east and north of a corner near Madrid."""
    return (440000 + 1000 * x, 4470000 + 1000 * y)


def utm_square(x0, y0, x1, y1, clockwise=True):
    # Shapefiles go clockwise round an outer ring and anticlockwise round a hole.
    ring = [utm(x0, y0), utm(x0, y1), utm(x1, y1), utm(x1, y0), utm(x0, y0)]
    return ring if clockwise else ring[::-1]


# The squares of LAYER, in ETRS89 / UTM zone 30 as MITECO publishes its
# vegetation series (member names as in MITECO's zip), plus a null shape.
# The labels are in Windows-1252 with no .cpg and code page byte 0, so the
# reader has to work the encoding out from the bytes.
squares = [
    [utm_square(0, 0, 10, 10), utm_square(4, 4, 6, 6, clockwise=False)],
    [utm_square(20, 0, 22, 2), utm_square(30, 0, 32, 2)],
    [utm_square(8, 8, 12, 12)],
    None,
]
fields = [('SERIES', 'C', 16), ('TIPO', 'C', 4), ('OBJECTID', 'N', 9)]
rows = [['Peña-1', 'A', 1], ['Islas-2', 'B', 2], ['Solapé-3', 'Z', 3], ['Nada-4', 'A', 4]]
shp, shx = shapefile(squares)
points_shp, points_shx = shapefile([(441000.0, 4471000.0)], shape_type=1)
os.makedirs('series_p', exist_ok=True)
for name, data in {'Series_p.shp': shp, 'Series_p.shx': shx, 'Series_p.prj': UTM30_PRJ.encode('ascii'),
                   'Series_p.dbf': dbf(fields, rows, 'cp1252'),
                   # The same table with the code page byte set (0x59: Windows-1252), and in UTF-8:
                   'Series_p_ldid59.dbf': dbf(fields, rows, 'cp1252', 0x59),
                   'Series_p_utf8.dbf': dbf(fields, rows, 'utf-8'),
                   'Points.shp': points_shp, 'Points.shx': points_shx, 'Points.prj': UTM30_PRJ.encode('ascii'),
                   'Points.dbf': dbf([('NAME', 'C', 10)], [['dot']], 'ascii')}.items():
    with open(os.path.join('series_p', name), 'wb') as f:
        f.write(data)
with zipfile.ZipFile('series_p.zip', 'w', compression=zipfile.ZIP_DEFLATED) as z:
    for name in ['Series_p.shp', 'Series_p.shx', 'Series_p.prj', 'Series_p.dbf',
                 'Points.shp', 'Points.shx', 'Points.prj', 'Points.dbf']:
        z.write(os.path.join('series_p', name), name)

# The provinces of provinces.geojson as GADM's shapefile zip, which holds
# every level side by side (only level 2 here), with a .cpg saying UTF-8.
provinces = [[[(-4, 40), (-4, 41), (-3, 41), (-3, 40), (-4, 40)]],
             [[(-3, 40), (-3, 41), (-2, 41), (-2, 40), (-3, 40)]]]
shp, shx = shapefile(provinces)
table = dbf([('GID_2', 'C', 10), ('NAME_1', 'C', 26), ('NAME_2', 'C', 22)],
            [['ESP.1.1_1', 'Somewhere', 'Alpha'], ['ESP.1.2_1', 'Somewhere', 'Beta']], 'utf-8')
with zipfile.ZipFile('gadm41_ESP_shp.zip', 'w', compression=zipfile.ZIP_DEFLATED) as z:
    for name, data in {'gadm41_ESP_2.shp': shp, 'gadm41_ESP_2.shx': shx, 'gadm41_ESP_2.dbf': table,
                       'gadm41_ESP_2.prj': WGS84_PRJ.encode('ascii'), 'gadm41_ESP_2.cpg': b'UTF-8'}.items():
        z.writestr(name, data)

"""Writes the test GeoTIFFs with GDAL (through rasterio), the reference
implementation, so the specs test that we read what GDAL writes.

Needs: pip install rasterio numpy. Run from anywhere:
    python make_fixtures.py
It rewrites the .tif files next to it and expected.json, which holds, for
each file, what rasterio reads back: georeferencing, nodata, scale/offset
and every cell of the first band.
"""
import json
import os

import numpy as np
import rasterio
from rasterio.transform import from_origin

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 37, 23  # odd sizes, so the last strips and tiles are partial


def grid(dtype):
    col, row = np.meshgrid(np.arange(W), np.arange(H))
    if np.dtype(dtype).kind == "f":
        return (col * 0.5 - row * 0.25 + 0.125).astype(dtype)
    if np.dtype(dtype).kind == "u":
        return ((col * 7 + row * 13) % 200 + 1).astype(dtype)
    return ((col * 7 + row * 13) % 251 - 50).astype(dtype)


UTM30 = dict(crs="EPSG:25830", transform=from_origin(430000, 4485000, 1000, 1000))
LONLAT = dict(crs="EPSG:4326", transform=from_origin(-3.9, 40.5, 1 / 120, 1 / 120))

FIXTURES = {
    # name: (dtype, georeferencing, creation options, extras)
    "strips_none_int16_le": ("int16", UTM30, dict(blockysize=5), dict(nodata=-9999)),
    "strips_none_int16_be": ("int16", UTM30, dict(blockysize=5, ENDIANNESS="BIG"), dict(nodata=-9999)),
    "tiles_deflate_int16": ("int16", UTM30, dict(tiled=True, blockxsize=16, blockysize=16, compress="deflate"),
                            dict(nodata=-9999)),
    "tiles_lzw_pred2_uint16": ("uint16", UTM30, dict(tiled=True, blockxsize=16, blockysize=16, compress="lzw",
                                                     predictor=2), {}),
    "strips_deflate_pred2_int32_be": ("int32", UTM30, dict(blockysize=4, compress="deflate", predictor=2,
                                                           ENDIANNESS="BIG"), {}),
    "tiles_deflate_pred3_float32": ("float32", LONLAT, dict(tiled=True, blockxsize=16, blockysize=16,
                                                            compress="deflate", predictor=3), dict(nodata=np.nan)),
    "strips_lzw_pred3_float32_be": ("float32", LONLAT, dict(blockysize=3, compress="lzw", predictor=3,
                                                            ENDIANNESS="BIG"), {}),
    "strips_none_float64": ("float64", LONLAT, dict(blockysize=8), {}),
    "bigtiff_deflate_int32": ("int32", UTM30, dict(BIGTIFF="YES", blockysize=6, compress="deflate"), {}),
    "uint8_lonlat": ("uint8", LONLAT, dict(blockysize=23), {}),
    "pixel_is_point": ("int16", UTM30, dict(blockysize=23), dict(area_or_point="Point")),
    "scaled_uint16": ("uint16", LONLAT, dict(blockysize=7, compress="deflate"), dict(scale=0.1, offset=-273.15)),
    "three_bands": ("int16", UTM30, dict(blockysize=23), dict(bands=3)),
    "packbits_unsupported": ("uint8", UTM30, dict(compress="packbits"), {}),
}


def write(name, dtype, georef, options, extras):
    path = os.path.join(HERE, f"{name}.tif")
    data = grid(dtype)
    nodata = extras.get("nodata")
    if nodata is not None:
        data[2, 3] = nodata
        data[H - 1, W - 1] = nodata
    bands = extras.get("bands", 1)
    profile = dict(driver="GTiff", width=W, height=H, count=bands, dtype=dtype, nodata=nodata, **georef, **options)
    with rasterio.open(path, "w", **profile) as out:
        for band in range(1, bands + 1):
            out.write(data + (band - 1) * 1000 if bands > 1 else data, band)
        if "area_or_point" in extras:
            out.update_tags(AREA_OR_POINT=extras["area_or_point"])
        if "scale" in extras:
            out.scales = (extras["scale"],)
            out.offsets = (extras["offset"],)
    return path


def expected(path):
    with rasterio.open(path) as r:
        band = r.read(1)
        return {
            "epsg": r.crs.to_epsg(),
            "width": r.width,
            "height": r.height,
            "bounds": list(r.bounds),
            "cell_size": [abs(r.transform.a), abs(r.transform.e)],
            "nodata": None if r.nodata is None else ("nan" if np.isnan(r.nodata) else r.nodata),
            "scale": r.scales[0],
            "offset": r.offsets[0],
            "cells": [[None if (np.issubdtype(band.dtype, np.floating) and np.isnan(v)) else v.item() for v in row]
                      for row in band],
        }


def main():
    results = {}
    for name, (dtype, georef, options, extras) in FIXTURES.items():
        path = write(name, dtype, georef, options, extras)
        if name.endswith("unsupported"):
            continue
        results[name] = expected(path)
    # A TIFF with no georeferencing at all.
    plain = os.path.join(HERE, "plain_tiff.tif")
    with rasterio.open(plain, "w", driver="GTiff", width=4, height=4, count=1, dtype="uint8") as out:
        out.write(np.zeros((4, 4), dtype="uint8"), 1)
    for leftover in os.listdir(HERE):
        if leftover.endswith(".aux.xml"):
            os.remove(os.path.join(HERE, leftover))
    with open(os.path.join(HERE, "expected.json"), "w") as out:
        json.dump(results, out, indent=1)
    print(f"wrote {len(FIXTURES) + 1} files and expected.json")


if __name__ == "__main__":
    main()

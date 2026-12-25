# geotiff

Read values from GeoTIFF rasters in pure Ruby: from a file on disk, or piece by piece from a web server.

No GDAL, no native extensions, no dependencies beyond Ruby's standard library. It reads only the parts of
a file it needs, so you can sample a 100 MB global climate raster at a few thousand points by fetching a
few MB of it.

```ruby
require 'geotiff'

Geotiff.open('precipitation.tif') do |raster|
  raster.epsg                        # => 25830 (ETRS89 / UTM zone 30N)
  raster.value(440_000, 4_474_000)   # => 458
  raster.values([[440_000, 4_474_000], [445_000, 4_470_000]])   # => [458, 447]
end

# Over HTTP, with Range requests: only the blocks under the points are fetched.
source = Geotiff::Source::Http.new(
  'https://os.zhdk.cloud.switch.ch/chelsav2/GLOBAL/climatologies/1981-2010/bio/CHELSA_bio1_1981-2010_V.2.1.tif',
  headers: { 'User-Agent' => 'my-app (https://example.org)' }
)
raster = Geotiff::Raster.new(source)
raster.value(-3.70, 40.42).round(2)   # => 14.65 (degrees C: the file's scale and offset are applied)
```

## What it does

- **Values at points**, in the raster's own coordinates (see `#epsg`). `nil` outside the grid or where the
  file says there is no data. GDAL's scale and offset are applied, so CHELSA's stored integers come out as
  degrees Celsius.
- **Many points at once** (`#values`): each block of the file is read and decoded once, however many points
  fall in it.
- **Rows** (`#row`): a whole row of raw cell values.
- **Grid facts**: `#width`, `#height`, `#bounds`, `#cell_size`, `#centre(col, row)`, `#cell(x, y)`,
  `#nodata`, `#scale`, `#offset`, and the GeoTIFF keys (`#keys`).

Supported: strips and tiles; no compression, deflate and LZW; the horizontal (2) and floating point (3)
predictors; 8-, 16-, 32- and 64-bit integer cells and 32- and 64-bit float cells; little- and big-endian;
classic TIFF and BigTIFF; grids registered at cell corners or centres. Of a multi-band file, the first band
is read.

Not supported (it says so with `Geotiff::Unsupported`): JPEG, PackBits, LERC, Zstandard and other
compressions; bands stored separately; rotated grids. It reads values; it does not write files, draw
images or reproject coordinates.

## Errors

`Geotiff::Malformed` for something that is not a TIFF or is damaged; `Geotiff::Unsupported` for a valid
file using a feature listed above as not supported (the message names it); both are `Geotiff::Error`s.

## How it is tested

The test files are written by GDAL itself (`spec/fixtures/make_fixtures.py`, through rasterio), one per
feature, and every cell we read must equal what GDAL reads back. On real data: MITECO's precipitation grid
(from its WCS) and CHELSA's global bio1 raster, where all 9,110 sampled points gave exactly rasterio's
values, in 3 HTTP requests.

```sh
rspec spec
```

## Why

Written for [Germplasm.NET](https://github.com/wilkinsonlab/germplasm.net), whose tools read publishers'
maps at run time to analyse where plant genetic resources are conserved. We found no Ruby gem that reads
GeoTIFF values without GDAL, so we wrote one and share it.

## Licence

MIT. Copyright (c) 2026 Wilkinson Laboratory for Biological Informatics.

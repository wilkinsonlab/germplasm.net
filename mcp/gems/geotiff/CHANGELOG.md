# Changelog

## [0.1.0] - 2026-12-25

### Added
- Reading GeoTIFF values in pure Ruby: strips and tiles; no compression, deflate, LZW; predictors 2 and 3;
  integer and float cells; both byte orders; classic TIFF and BigTIFF; PixelIsPoint grids; GDAL nodata,
  scale and offset; the first band of multi-band files.
- Sources: a file on disk, bytes in memory, and a file on a web server read with HTTP Range requests
  (blocks close together are fetched in one request).

### Checked
- Every cell of 14 test files written by GDAL, as GDAL reads them; MITECO's precipitation grid; CHELSA's
  global bio1 raster at 9,110 points, identical to rasterio.

### Credits
- Mark Wilkinson asked for the reader to be a gem of its own, "for the rest of the world to use", while we
  built it for Germplasm.NET's precipitation and ELC map tools.

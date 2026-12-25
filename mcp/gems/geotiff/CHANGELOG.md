# Changelog

## [0.2.1] - 2026-12-25

### Fixed
- Range requests ask for the file's own bytes (`Accept-Encoding: identity`). Net::HTTP asks for gzip by
  default, and a server allowed to compress may then apply the byte range to the compressed stream: the
  bytes read were gzip, not the file (found on a WebDAV server holding a map Germplasm.NET had saved). A
  compressed answer to a range request is now refused with `Unsupported`, like a server that ignores ranges,
  instead of being misread.

### Credits
- Found in Mark Wilkinson's live check of Germplasm.NET MCP 0.6.0.

## [0.2.0] - 2026-12-25

### Added
- Writing GeoTIFFs (`Geotiff.write`): one band of 8- to 64-bit integer or 32- or 64-bit float cells,
  deflate-compressed strips, the grid (tiepoint and pixel scale), the EPSG code as a geographic or projected
  system, and GDAL's nodata tag. For maps a program makes, such as Germplasm.NET's ELC maps.

### Checked
- Every cell type writes and reads back unchanged; rasterio (GDAL) reads written files with the same grid,
  coordinate system, nodata value and cells (a 1705 x 973 byte grid in EPSG:4326 and a float grid in UTM).

### Credits
- Mark Wilkinson chose to save ELC maps as GeoTIFF files that other tools can read as map layers, which
  needed the writer.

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

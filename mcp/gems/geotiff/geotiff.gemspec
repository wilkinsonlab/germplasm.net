require_relative 'lib/geotiff/version'

Gem::Specification.new do |spec|
  spec.name = 'geotiff'
  spec.version = Geotiff::VERSION
  spec.authors = ['Mark Wilkinson', 'Germplasm.NET contributors']
  spec.summary = 'Read values from GeoTIFF rasters in pure Ruby, from disk or over HTTP, and write simple GeoTIFFs.'
  spec.description = <<~TEXT
    Reads cell values from GeoTIFF files with nothing but Ruby's standard
    library: strips and tiles; no compression, deflate or LZW; the
    horizontal and floating point predictors; integer and float cells;
    either byte order; classic TIFF and BigTIFF. It reads only the blocks it
    needs, so large rasters can be read in part from a web server with HTTP
    Range requests. It also writes single-band GeoTIFFs that GDAL reads. No
    GDAL, no native extensions.
  TEXT
  spec.homepage = 'https://github.com/wilkinsonlab/germplasm.net/tree/main/mcp/gems/geotiff'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.1'
  spec.metadata = {
    'source_code_uri' => spec.homepage,
    'changelog_uri' => "#{spec.homepage}/CHANGELOG.md",
    'rubygems_mfa_required' => 'true'
  }
  spec.files = Dir['lib/**/*.rb', 'README.md', 'CHANGELOG.md', 'LICENSE']
  spec.require_paths = ['lib']
end

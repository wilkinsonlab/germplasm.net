require_relative 'selection'

module MapLayers
  # The kinds of distribution this server can read now (Reader.read). The
  # others are listed by map_layers but marked not usable, so an agent does
  # not plan a step that assign_units will refuse.
  READABLE = %i[geojson wfs shapefile wcs geotiff].freeze
  # Rasters: grids of values rather than areas with outlines.
  RASTERS = %i[wcs geotiff].freeze

  # One way to get a layer's data: a file to download, or a web service
  # (dcat:Distribution). Built from the layer's DCAT record by {Catalog}.
  # +no_data+: for a raster whose files do not say it, the cell value that
  # means no data (gnl:noDataValue), as a Float; nil otherwise.
  # +unit_labels+: for a category raster, a label per cell value ("12" =>
  # "climate 1, terrain 2, soil 3"; an ELC map's legend); nil otherwise.
  Distribution = Struct.new(
    :iri, :title, :download_url, :access_url, :media_type, :package_format, :crs, :license,
    :packaged_files, :unit_attribute, :label_attribute, :filter_attribute, :filter_values,
    :feature_type, :coverage, :service_type, :service_endpoint, :no_data, :unit_labels,
    keyword_init: true
  ) do
    # What kind of source this is, worked out from standard DCAT terms:
    # - :wfs, :wms, :wcs: the access service conforms to the OGC service type;
    # - :shapefile, :geojson, :geotiff: from the IANA media type (dcat:mediaType);
    # - nil: something this server cannot read (yet).
    def kind
      return :wfs if service_type.to_s.include?('/serviceType/ogc/wfs')
      return :wms if service_type.to_s.include?('/serviceType/ogc/wms')
      return :wcs if service_type.to_s.include?('/serviceType/ogc/wcs')

      case media_type_name
      when 'application/vnd.shp', 'application/x-shapefile' then :shapefile
      when 'application/geo+json', 'application/vnd.geo+json' then :geojson
      when 'image/tiff', 'image/geotiff', 'application/geotiff' then :geotiff
      end
    end

    # "application/geo+json" from an IANA IRI such as
    # https://www.iana.org/assignments/media-types/application/geo+json
    # (or a plain media type string, parameters dropped: "image/tiff;
    # application=geotiff" is image/tiff).
    def media_type_name
      media_type.to_s.split('/media-types/').last.to_s.split(';').first.to_s.strip.downcase
    end

    def raster?
      RASTERS.include?(kind)
    end

    # Is the download a zip, with the layer in gnl:packagedFile?
    def zipped?
      package_format.to_s.downcase.end_with?('zip') || download_url.to_s.downcase.end_with?('.zip')
    end

    # Where to send requests: the download, or the service.
    def url
      download_url || service_endpoint || access_url
    end

    # What a reader must keep for this layer's points (see {Selection}).
    def selection(within: nil)
      filter = filter_attribute ? { filter_attribute => filter_values } : {}
      Selection.new(keep: [unit_attribute, label_attribute].compact, filter: filter, within: within)
    end

    # A unit's identifier and name from a feature's kept attributes.
    def unit_of(properties)
      id = properties[unit_attribute].to_s
      { 'unit' => id, 'label' => (label_attribute ? properties[label_attribute].to_s : id) }
    end
  end

  # A map layer (a gnl:MapLayer dcat:Dataset): what its units are, where it
  # applies, who publishes it under which licence, and its distributions.
  # +bbox+ is the area it covers, [min_lon, min_lat, max_lon, max_lat], from
  # its dct:spatial dcat:bbox; nil when the record does not say.
  # A map layer. Most have distributions of their own. A layer published in
  # separate pieces (MITECO's vegetation series: the Peninsula with the
  # Balearics, and the Canaries) is a parent with +parts+ instead: a DCAT
  # dataset series, whose members say dcat:inSeries (or dct:hasPart from the
  # parent). Each part is a layer in its own right.
  # +alternatives+: IRIs of layers with the same kind of units for the same
  # area from another publisher (gnl:alternativeLayer), used when none of
  # this layer's sources can be read (Assignment.run_with_alternatives).
  # +cell_value+: for a raster, :category (each value a unit) or :measurement
  # (each value a quantity, so points get numbers, not units); nil otherwise.
  Layer = Struct.new(:iri, :title, :description, :unit_kind, :themes, :license, :publisher, :publisher_name,
                     :source, :landing_page, :bbox, :distributions, :parts, :alternatives, :cell_value,
                     keyword_init: true) do
    # Does it give each point a number (a measurement raster) rather than units?
    def measurement?
      cell_value == :measurement
    end

    # Does the layer cover this bounding box (at least in part)? Yes when
    # either is unknown.
    def covers?(box)
      box.nil? || bbox.nil? || Geometry.overlap?(bbox, box)
    end

    # Do all these words appear in its title, description or unit kind?
    # (Case ignored; no words means yes.)
    def mentions?(text)
      return true if text.to_s.strip.empty?

      haystack = [title, description, unit_kind].join(' ').downcase
      text.downcase.split.all? { |word| haystack.include?(word) }
    end

    # Is it in this INSPIRE theme, given as an IRI or its last part ("au")?
    def in_theme?(theme)
      return true if theme.to_s.strip.empty?

      themes.any? { |t| t == theme || t.end_with?("/#{theme}") }
    end

    # A short description for a tool's answer.
    def summary
      { 'layer' => iri, 'title' => title, 'unit_kind' => unit_kind, 'publisher' => publisher_name || publisher,
        'license' => license, 'source' => source, 'themes' => themes, 'covers' => bbox,
        'parts' => (parts.map(&:title) if parts.any?), 'formats' => formats,
        'gives' => measurement? ? 'a value per point' : 'units', 'usable' => usable?,
        'not_usable_because' => not_usable_because,
        'alternatives' => (alternatives if Array(alternatives).any?) }.compact
    end

    # The kinds of source it can be read from (its parts', for a parent).
    def formats
      all_distributions.map { |d| d.kind&.to_s || 'unsupported' }.uniq
    end

    # Can assign_units read it now (at least one source of a kind this
    # server reads)? Whether the publisher is up is only known when it is used.
    def usable?
      all_distributions.any? { |d| READABLE.include?(d.kind) }
    end

    # Why not, for an unusable layer; nil for a usable one.
    def not_usable_because
      return if usable?

      "This server cannot read #{formats.join(' or ')} maps yet, so assign_units cannot use this layer."
    end

    def all_distributions
      distributions + parts.flat_map(&:distributions)
    end
  end
end

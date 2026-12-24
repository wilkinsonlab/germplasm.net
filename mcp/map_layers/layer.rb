require_relative 'selection'

module MapLayers
  # One way to get a layer's data: a file to download, or a web service
  # (dcat:Distribution). Built from the layer's DCAT record by {Catalog}.
  Distribution = Struct.new(
    :iri, :title, :download_url, :access_url, :media_type, :package_format, :crs, :license,
    :packaged_files, :unit_attribute, :label_attribute, :filter_attribute, :filter_values,
    :feature_type, :service_type, :service_endpoint,
    keyword_init: true
  ) do
    # What kind of source this is, worked out from standard DCAT terms:
    # - :wfs, :wms: the access service conforms to the OGC service type;
    # - :shapefile, :geojson: from the IANA media type (dcat:mediaType);
    # - nil: something this server cannot read (yet).
    def kind
      return :wfs if service_type.to_s.include?('/serviceType/ogc/wfs')
      return :wms if service_type.to_s.include?('/serviceType/ogc/wms')

      case media_type_name
      when 'application/vnd.shp', 'application/x-shapefile' then :shapefile
      when 'application/geo+json', 'application/vnd.geo+json' then :geojson
      end
    end

    # "application/geo+json" from an IANA IRI such as
    # https://www.iana.org/assignments/media-types/application/geo+json
    # (or a plain media type string).
    def media_type_name
      media_type.to_s.split('/media-types/').last.to_s.downcase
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
  Layer = Struct.new(:iri, :title, :description, :unit_kind, :themes, :license, :publisher, :publisher_name,
                     :source, :landing_page, :bbox, :distributions, keyword_init: true) do
    # Does the layer cover this bounding box (at least in part)?
    def covers?(box)
      bbox.nil? || Geometry.overlap?(bbox, box)
    end

    # A short description for a tool's answer.
    def summary
      { 'layer' => iri, 'title' => title, 'unit_kind' => unit_kind, 'publisher' => publisher_name || publisher,
        'license' => license, 'source' => source, 'themes' => themes, 'covers' => bbox,
        'formats' => distributions.map { |d| d.kind&.to_s || 'unsupported' }.uniq }.compact
    end
  end
end

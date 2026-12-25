module Elc
  # The variables an ELC map can be made from, by component. Each comes
  # from a measurement layer of the Germplasm.NET map-layer catalogue, read
  # from its publisher at run time, or is worked out from others:
  # available water (two SoilGrids layers), slope (the elevation layer),
  # latitude and longitude (the cells themselves).
  #
  # The defaults are CAPFITOGEN3's ELCmapas defaults (its parameters
  # template, 2026): mean annual temperature, annual precipitation and
  # precipitation of the warmest quarter; topsoil silt, sand and available
  # water; elevation, slope, latitude and longitude. Until the study's
  # authors choose otherwise (Mark, 2026-12-25).
  module Variables
    CATALOG = 'https://germplasm-net.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#'.freeze
    # In the order of CAPFITOGEN's category codes: bioclimatic, geophysical, edaphic.
    COMPONENTS = %w[climate terrain soil].freeze

    # +layer+: a measurement layer's IRI; +derived+: how it is worked out
    # (:available_water, :slope, :latitude, :longitude) when not a layer.
    Variable = Struct.new(:name, :label, :unit, :component, :layer, :derived, keyword_init: true) do
      def to_h
        { 'name' => name, 'label' => label, 'unit' => unit, 'component' => component, 'layer' => layer,
          'derived' => derived&.to_s }.compact
      end
    end

    BUILT_IN = [
      Variable.new(name: 'annual_mean_temperature', label: 'Mean annual air temperature, 1981-2010 (CHELSA bio1)',
                   unit: 'degrees C', component: 'climate', layer: "#{CATALOG}chelsa-bio1"),
      Variable.new(name: 'annual_precipitation', label: 'Annual precipitation, 1981-2010 (CHELSA bio12)',
                   unit: 'mm', component: 'climate', layer: "#{CATALOG}chelsa-bio12"),
      Variable.new(name: 'warmest_quarter_precipitation',
                   label: 'Precipitation of the warmest quarter, 1981-2010 (CHELSA bio18)',
                   unit: 'mm', component: 'climate', layer: "#{CATALOG}chelsa-bio18"),
      Variable.new(name: 'silt', label: 'Silt content of the topsoil, 0-5 cm (SoilGrids)', unit: 'g/kg',
                   component: 'soil', layer: "#{CATALOG}soilgrids-silt-0-5cm"),
      Variable.new(name: 'sand', label: 'Sand content of the topsoil, 0-5 cm (SoilGrids)', unit: 'g/kg',
                   component: 'soil', layer: "#{CATALOG}soilgrids-sand-0-5cm"),
      Variable.new(name: 'available_water',
                   label: 'Available water of the topsoil, 0-5 cm: water content at field capacity (33 kPa) ' \
                          'less at wilting point (1500 kPa) (SoilGrids)',
                   unit: '10^-3 cm3/cm3', component: 'soil', derived: :available_water),
      Variable.new(name: 'elevation', label: 'Elevation (IGN, MDT 1 km)', unit: 'm', component: 'terrain',
                   layer: "#{CATALOG}ign-elevation-es"),
      Variable.new(name: 'slope', label: 'Slope, from the elevation (Horn 1981)', unit: 'degrees',
                   component: 'terrain', derived: :slope),
      Variable.new(name: 'latitude', label: 'Latitude of the cell centre', unit: 'degrees',
                   component: 'terrain', derived: :latitude),
      Variable.new(name: 'longitude', label: 'Longitude of the cell centre', unit: 'degrees',
                   component: 'terrain', derived: :longitude)
    ].freeze

    # The layers available water is worked out from (field capacity, wilting point).
    WATER_LAYERS = ["#{CATALOG}soilgrids-wv0033-0-5cm", "#{CATALOG}soilgrids-wv1500-0-5cm"].freeze
    ELEVATION = "#{CATALOG}ign-elevation-es".freeze

    module_function

    def defaults(component)
      BUILT_IN.select { |v| v.component == component }
    end

    def names
      BUILT_IN.map(&:name)
    end

    # The variables of one component, from what the caller gave: built-in
    # names, or IRIs of measurement layers (from map_layers). Nothing given:
    # the defaults.
    # @param find [#call] layer IRI -> MapLayers::Layer or nil
    # @raise [ArgumentError] for an unknown name, or a layer that gives units
    def chosen(component, given, find:)
      list = Array(given).map(&:to_s).map(&:strip).reject(&:empty?)
      return defaults(component) if list.empty?

      list.map { |item| built_in(item, component) || from_layer(item, component, find) }
    end

    def built_in(name, component)
      found = BUILT_IN.find { |v| v.name == name } or return
      found.component == component ? found : found.dup.tap { |v| v.component = component }
    end

    def from_layer(iri, component, find)
      layer = find.call(iri)
      unless layer
        raise ArgumentError, "#{iri} is neither a variable name (#{names.join(', ')}) nor a map layer " \
                             'that map_layers lists'
      end
      raise ArgumentError, "#{layer.title} gives units, not a value per point, so it cannot be an ELC variable" \
        unless layer.measurement?

      Variable.new(name: iri, label: layer.title, unit: layer.unit_kind, component: component, layer: iri)
    end
  end
end

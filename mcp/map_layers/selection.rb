require_relative 'geometry'

module MapLayers
  # What a format reader should keep while it reads a layer, so that only
  # the features we need are ever held in memory:
  # - +keep+: the attribute names to keep (e.g. the unit's name), the rest
  #   are dropped;
  # - +where+ (given as filter:): {attribute => [allowed values]}, e.g. the
  #   notebook's Natura 2000 rule {"TIPO" => ["A", "B", "C"]}; empty keeps
  #   everything. (Not called +filter+: that would hide Ruby's own
  #   Struct#filter.)
  # - +within+: a bounding box [min_x, min_y, max_x, max_y] around the
  #   points, in the layer's coordinates; features outside it are dropped.
  #   nil keeps features anywhere.
  Selection = Struct.new(:keep, :where, :within) do
    def initialize(keep: [], filter: {}, within: nil)
      super(Array(keep).map(&:to_s), (filter || {}).transform_keys(&:to_s), within)
    end

    # Do this feature's attributes pass the filter?
    def wanted?(properties)
      where.all? { |name, values| Array(values).map(&:to_s).include?(properties[name].to_s.strip) }
    end

    # Is a feature with this bounding box near the points?
    def near?(bbox)
      within.nil? || Geometry.overlap?(bbox, within)
    end

    # The attributes to keep, as strings (stripped: shapefile text is
    # space-padded).
    def kept(properties)
      keep.to_h { |name| [name, properties[name]&.to_s&.strip] }
    end

    # Every attribute a reader must decode: the kept ones and the filter's.
    def attributes
      (keep + where.keys).uniq
    end
  end
end

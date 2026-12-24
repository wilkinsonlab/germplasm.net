require_relative 'locator'
require_relative 'reader'

module MapLayers
  # None of a layer's distributions could be read.
  class NoSource < StandardError; end

  # Places points in a layer's units: the work behind the assign_units tool.
  #
  # The layer's distributions are tried in order of preference, and the
  # first one that can be read is used:
  # 1. a web service (WFS): it sends only the units around the points;
  # 2. a shapefile: full detail, and names as the publisher wrote them;
  # 3. GeoJSON.
  # If an earlier one failed (publisher down, format not supported yet), the
  # answer says so in +notes+.
  class Assignment
    MAX_POINTS = 5_000
    PREFERENCE = { wfs: 0, shapefile: 1, geojson: 2 }.freeze
    # Degrees added around the points' box, so units whose edge is just
    # beside a point are still fetched.
    MARGIN = 0.01

    Point = Struct.new(:id, :latitude, :longitude)

    attr_reader :layer, :points, :distribution, :downloads, :notes, :rows, :started, :finished

    # @param points [Array<Hash>] {"id", "latitude", "longitude"} each
    # @raise [ArgumentError] for points that cannot be used
    def initialize(layer, points)
      @layer = layer
      @points = Assignment.points(points)
    end

    # @return [Assignment] self, with rows, distribution, downloads and notes
    # @raise [NoSource] if no distribution could be read
    def run(now: Time.now)
      @started = now
      failures = []
      candidates.each do |distribution|
        result = Reader.read(distribution, within: box, now: now)
        return finish(distribution, result, failures)
      rescue Unsupported, Http::Error, ArgumentError => e
        failures << "#{distribution.title || distribution.iri}: #{e.message}"
      end
      raise NoSource, "No source of the layer \"#{layer.title}\" could be read: #{failures.join('; ')}"
    end

    # How many points fell in each unit, most first; and how many in none.
    def summary
      counts = Hash.new(0)
      labels = {}
      rows.each do |row|
        row['units'].each do |unit|
          counts[unit['unit']] += 1
          labels[unit['unit']] = unit['label']
        end
      end
      units = counts.sort_by { |unit, n| [-n, labels[unit].to_s] }
                    .map { |unit, n| { 'unit' => unit, 'label' => labels[unit], 'points' => n } }
      { 'points' => rows.size, 'placed' => rows.count { |r| r['units'].any? },
        'in_no_unit' => rows.count { |r| r['units'].empty? }, 'units' => units }
    end

    # Checks and converts the points given to the tool.
    # @raise [ArgumentError]
    def self.points(list)
      list = Array(list)
      raise ArgumentError, 'Give at least one point.' if list.empty?
      raise ArgumentError, "Give at most #{MAX_POINTS} points in one call." if list.size > MAX_POINTS

      list.each_with_index.map { |point, i| point(point, i + 1) }
    end

    # One point: decimal latitude and longitude within range, and an id
    # (its position in the list when none is given).
    def self.point(point, number)
      point = point.to_h.transform_keys(&:to_s)
      lat = Float(point['latitude'], exception: false)
      lon = Float(point['longitude'], exception: false)
      unless lat&.between?(-90, 90) && lon&.between?(-180, 180)
        raise ArgumentError, "Point #{number} needs decimal latitude (-90..90) and longitude (-180..180)."
      end

      Point.new((point['id'] || number).to_s, lat, lon)
    end

    private

    def candidates
      layer.distributions.sort_by { |d| PREFERENCE.fetch(d.kind, PREFERENCE.size) }
    end

    # [min_lon, min_lat, max_lon, max_lat] around the points.
    def box
      lons = points.map(&:longitude)
      lats = points.map(&:latitude)
      [lons.min - MARGIN, lats.min - MARGIN, lons.max + MARGIN, lats.max + MARGIN]
    end

    def finish(distribution, result, failures)
      @distribution = distribution
      @downloads = result.downloads
      @notes = failures.map { |f| "Not used: #{f}." } + result.notes
      locator = Locator.new(result.features)
      @rows = points.map do |point|
        units = locator.features_at(point.longitude, point.latitude).map { |f| distribution.unit_of(f.properties) }
        { 'id' => point.id, 'latitude' => point.latitude, 'longitude' => point.longitude, 'units' => units.uniq }
      end
      @finished = Time.now
      self
    end
  end
end

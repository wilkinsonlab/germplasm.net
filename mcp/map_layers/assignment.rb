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
  #
  # A parent layer (a map published in pieces, see Layer) is done part by
  # part: every part covering the points is read, and each point gets the
  # units of all of them.
  class Assignment
    MAX_POINTS = 5_000
    PREFERENCE = { wfs: 0, shapefile: 1, geojson: 2 }.freeze
    # Degrees added around the points' box, so units whose edge is just
    # beside a point are still fetched.
    MARGIN = 0.01

    Point = Struct.new(:id, :latitude, :longitude)
    # What was read: the layer (a part, for a parent), its distribution, and
    # the downloads (files, or WFS answers) that the nanopub cites.
    Source = Struct.new(:layer, :distribution, :downloads)

    attr_reader :layer, :points, :sources, :notes, :rows, :started, :finished

    # @param points [Array<Hash>] {"id", "latitude", "longitude"} each
    # @raise [ArgumentError] for points that cannot be used
    def initialize(layer, points)
      @layer = layer
      @points = Assignment.points(points)
    end

    # @return [Assignment] self, with rows, sources and notes
    # @raise [NoSource] if no distribution (of a part, for a parent) could be read
    def run(now: Time.now)
      @started = now
      return run_parts(now) if layer.parts.any?

      failures = []
      candidates.each do |distribution|
        result = Reader.read(distribution, within: box, now: now)
        return finish(distribution, result, failures)
      rescue Unsupported, Http::Error, ArgumentError => e
        failures << "#{distribution.title || distribution.iri}: #{e.message}"
      end
      raise NoSource, "No source of the layer \"#{layer.title}\" could be read: #{failures.join('; ')}"
    end

    # Every download used, from every source.
    def downloads
      sources.flat_map(&:downloads)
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

    # Each part covering the points, as an assignment of its own; then each
    # point gets the units of every part.
    def run_parts(now)
      done = covering_parts.map { |part| Assignment.new(part, points.map(&:to_h)).run(now: now) }
      @sources = done.flat_map(&:sources)
      @notes = done.flat_map { |part| part.notes.map { |note| "#{part.layer.title}: #{note}" } }
      @rows = merged_rows(done)
      @finished = Time.now
      self
    end

    # The parts whose area overlaps the points' box.
    # @raise [NoSource] if there are none
    def covering_parts
      parts = layer.parts.select { |part| part.covers?(box) }
      raise NoSource, "None of the parts of \"#{layer.title}\" covers these points." if parts.empty?

      parts
    end

    # One row per point, with the units every part found for it.
    def merged_rows(done)
      points.each_with_index.map do |point, i|
        { 'id' => point.id, 'latitude' => point.latitude, 'longitude' => point.longitude,
          'units' => done.flat_map { |part| part.rows[i]['units'] }.uniq }
      end
    end

    def finish(distribution, result, failures)
      @sources = [Source.new(layer, distribution, result.downloads)]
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

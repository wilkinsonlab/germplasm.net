require 'uri'
require_relative 'point_index'
require_relative 'reader'

module MapLayers
  # None of a layer's distributions could be read.
  class NoSource < StandardError; end

  # Places points in a layer's units: the work behind the assign_units tool.
  #
  # The layer's distributions are tried in order of preference, and the
  # first one that can be read is used:
  # 1. a web service (WFS, or WCS for a raster): it sends only the area
  #    around the points;
  # 2. a shapefile, or a GeoTIFF: full detail, as the publisher made it;
  # 3. GeoJSON.
  #
  # A raster layer (a grid) gives each point a cell: a unit for a category
  # map (gnl:Category), a value for a measurement (gnl:Measurement, such as
  # rainfall), in the row's 'value'.
  # If an earlier one failed (publisher down, format not supported yet), the
  # answer says so in +notes+.
  #
  # A parent layer (a map published in pieces, see Layer) is done part by
  # part: every part covering the points is read, and each point gets the
  # units of all of them.
  class Assignment
    # Points given in the call itself; a saved set (PointSet) may have more.
    MAX_POINTS = 5_000
    PREFERENCE = { wfs: 0, wcs: 0, shapefile: 1, geotiff: 1, geojson: 2 }.freeze
    # Degrees added around the points' box, so units whose edge is just
    # beside a point are still fetched.
    MARGIN = 0.01

    Point = Struct.new(:id, :latitude, :longitude)
    # What was read: the layer (a part, for a parent), its distribution, and
    # the downloads (files, or WFS answers) that the nanopub cites.
    Source = Struct.new(:layer, :distribution, :downloads)

    attr_reader :layer, :points, :sources, :notes, :rows, :started, :finished, :requested

    # @param points [Array<Hash>] {"id", "latitude", "longitude"} each
    # @param max [Integer] the most points accepted
    # @raise [ArgumentError] for points that cannot be used
    def initialize(layer, points, max: MAX_POINTS)
      @layer = layer
      @points = Assignment.points(points, max: max)
    end

    # Like #run, but when none of the layer's sources can be read, its
    # alternative layers (gnl:alternativeLayer: the same kind of units for
    # the same area, from another publisher) are tried in turn. The answer
    # then says which layer was used instead, and why: its units and names
    # are the alternative's own.
    # @param find [Proc] layer IRI => Layer (Catalog.find)
    # @return [Assignment] the one that worked; +requested+ is set when it
    #   is an alternative's
    # @raise [NoSource] with every reason, if none could be read
    def self.run_with_alternatives(layer, points, find:, max: MAX_POINTS, now: Time.now)
      new(layer, points, max: max).run(now: now)
    rescue NoSource => e
      reasons = [e.message]
      Array(layer.alternatives).each do |iri|
        alternative = find.call(iri) or next
        begin
          return new(alternative, points, max: max).run(now: now).instead_of(layer, e.message)
        rescue NoSource => alt_error
          reasons << alt_error.message
        end
      end
      raise NoSource, reasons.join(' ')
    end

    # Marks this as standing in for the layer asked for.
    def instead_of(asked, reason)
      @requested = asked
      by = layer.publisher_name || layer.publisher
      @notes.unshift("#{reason} So the alternative layer \"#{layer.title}\"#{" (#{by})" if by} was used " \
                     "instead: its units and names are its own, not those of \"#{asked.title}\".")
      self
    end

    # @return [Assignment] self, with rows, sources and notes
    # @raise [NoSource] if no distribution (of a part, for a parent) could be read
    def run(now: Time.now)
      @started = now
      return run_parts(now) if layer.parts.any?

      failures = []
      down = false
      candidates.each do |distribution|
        result = Reader.read(distribution, within: box, now: now)
        return finish(distribution, result, failures)
      rescue Unsupported, Http::Error, ArgumentError => e
        down ||= publisher_down?(e)
        failures << failure(distribution, e)
      end
      raise NoSource, no_source_message(failures, publisher_down: down)
    end

    # Every download used, from every source.
    def downloads
      sources.flat_map(&:downloads)
    end

    # How many points fell in each unit, most first; and how many in none.
    # For a measurement layer: how many points have a value, and how the
    # values spread.
    def summary
      layer.measurement? ? value_summary : unit_summary
    end

    # Checks and converts the points given to the tool.
    # @raise [ArgumentError]
    def self.points(list, max: MAX_POINTS)
      list = Array(list)
      raise ArgumentError, 'Give at least one point.' if list.empty?
      raise ArgumentError, "Give at most #{max} points in one call." if list.size > max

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

    def unit_summary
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

    # Why one distribution could not be used. When the publisher's server is
    # down or failing, it says so plainly, naming the publisher and the
    # server, so nobody blames the question or Germplasm.NET.
    def failure(distribution, error)
      return "#{distribution.title || distribution.iri}: #{error.message}" unless publisher_down?(error)

      host = distribution.url && URI(distribution.url.to_s).host
      what = distribution.kind == :wfs ? 'map service' : 'file server'
      state = error.status ? "is not responding (HTTP #{error.status})" : 'is not answering'
      run_by = layer.publisher_name ? ", run by #{layer.publisher_name}," : ''
      "The #{what} #{host}#{run_by} #{state}"
    end

    def publisher_down?(error)
      error.is_a?(Http::Unavailable) || (error.is_a?(Http::Error) && error.status.to_i >= 500)
    end

    def no_source_message(failures, publisher_down:)
      message = "No source of the layer \"#{layer.title}\" could be read. #{failures.uniq.join('; ')}."
      return message unless publisher_down

      "#{message} This is a problem at the publisher, not in Germplasm.NET; try again later."
    end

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
      done = covering_parts.map do |part|
        Assignment.new(part, points.map(&:to_h), max: points.size).run(now: now)
      end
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

    # One row per point, with the units every part found for it (and, for a
    # measurement, the first part's value).
    def merged_rows(done)
      points.each_with_index.map do |point, i|
        units = done.flat_map { |part| part.rows[i]['units'] }.uniq
        value = done.map { |part| part.rows[i]['value'] }.compact.first
        row(point, units, value)
      end
    end

    def finish(distribution, result, failures)
      @sources = [Source.new(layer, distribution, result.downloads)]
      @notes = failures.map { |f| "Not used: #{f}." } + result.notes
      units, values = place(distribution, result.parts)
      @rows = points.each_with_index.map { |point, i| row(point, units[i].uniq, values[i]) }
      @finished = Time.now
      self
    end

    def row(point, units, value)
      row = { 'id' => point.id, 'latitude' => point.latitude, 'longitude' => point.longitude, 'units' => units }
      row['value'] = value if layer.measurement?
      row
    end

    # Each point's units, in layer order, and (for a raster) its value. A
    # vector unit is tested against the points near it as it is read, then
    # let go (see PointIndex).
    def place(distribution, parts)
      units = Array.new(points.size) { [] }
      values = Array.new(points.size)
      parts.each do |part|
        next place_on_grid(part, units, values, distribution) if part.respond_to?(:raster)

        index = PointIndex.new(points, part.projection)
        part.features.each do |feature|
          index.inside(feature).each { |i| units[i] << distribution.unit_of(feature.properties) }
        end
      end
      [units, values]
    end

    # A grid: a category's cell is the point's unit (labelled by the
    # distribution's unit_labels, or its code); a measurement's cell is the
    # point's value.
    def place_on_grid(part, units, values, distribution)
      Raster.values(part, points).each_with_index do |cell, i|
        next if cell.nil?

        cell = tidy(cell)
        if layer.measurement?
          values[i] ||= cell
        else
          units[i] << { 'unit' => cell.to_s, 'label' => distribution.unit_labels&.[](cell.to_s) || cell.to_s }
        end
      end
    end

    # Cell values without float noise (14.650000000000034 → 14.65), and
    # whole numbers as integers.
    def tidy(cell)
      cell = cell.to_f.round(4)
      cell == cell.round ? cell.round : cell
    end

    def value_summary
      found = rows.filter_map { |row| row['value'] }.sort
      { 'points' => rows.size, 'with_value' => found.size, 'without_value' => rows.size - found.size,
        'values' => spread(found), 'units' => [] }
    end

    # Minimum, quartiles, maximum and mean of sorted values (nil when none).
    def spread(sorted)
      return if sorted.empty?

      at = ->(q) { tidy(sorted[((sorted.size - 1) * q).round]) }
      { 'min' => sorted.first, 'p25' => at.call(0.25), 'median' => at.call(0.5), 'p75' => at.call(0.75),
        'max' => sorted.last, 'mean' => tidy(sorted.sum / sorted.size.to_f) }
    end
  end
end

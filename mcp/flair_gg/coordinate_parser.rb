module FlairGg
  # Converts the coordinate encodings FLAIR-GG germplasm banks actually use
  # into WGS84 decimal degrees, for {Tools::SpeciesLocation}.
  # Moved unchanged from the FLAIR-GG VP (lib/mcp_tools/coordinate_parser.rb, 0.4.9).
  #
  # Banks are free to keep their own conventions (many genebanks record
  # passport coordinates in MCPD degrees/minutes), so normalising happens
  # here, on the reading side, rather than by asking every bank to reload.
  # The encodings below were all observed in live bank data (BGV,
  # 2026-12-04); the other five banks used plain decimals throughout.
  #
  # | format                       | example                    | result          |
  # |------------------------------|----------------------------|-----------------|
  # | +decimal+                    | <tt>40.4168</tt>           | as-is           |
  # | +mcpd_dm+                    | <tt>2822--N</tt>, <tt>00341--W</tt> | degrees + minutes |
  # | +mcpd_dms+                   | <tt>0013042W</tt>          | deg + min + sec |
  # | +dms+                        | <tt>42 52 47.26N</tt>      | deg + min + sec |
  # | +stripped_decimal_inferred+  | <tt>36252800</tt>          | 36.2528 - see below |
  # | +utm_unknown_zone+           | <tt>4490257.06</tt>        | nil (no zone)   |
  # | +stripped_decimal_unresolved+| <tt>-1629636</tt> alone    | nil (ambiguous) |
  # | +missing+ / +unparseable+    | <tt>-</tt>, <tt>4255julN</tt> | nil          |
  #
  # *Stripped decimals* are decimals whose point was lost on the way from a
  # spreadsheet, with a varying number of decimal places (+2851695+ is
  # 28.51695, +36252800+ is 36.252800). They're resolved by trying 6, 5 and
  # 4 implied places and keeping the only lat/lon combination that lands
  # inside one of {REGIONS} - a deliberate, FLAIR-GG-specific (Spain)
  # assumption agreed with the project lead. Two regions rather than one
  # box, because a longitude like +-1629636+ is plausible as both -1.63
  # (mainland) and -16.30 (Canaries); only the paired latitude decides.
  #
  # A cell holding several sites (<tt>39.80; 39.78</tt>, with a matching
  # longitude list) is split into one point per site.
  module CoordinateParser
    # Plausible collecting regions, used only to place a stripped decimal point.
    REGIONS = [
      { lat: (35.0..44.5), lon: (-10.0..4.6) },   # mainland Spain, Balearics, Ceuta/Melilla
      { lat: (27.4..29.5), lon: (-18.4..-13.3) }  # Canary Islands
    ].freeze

    IMPLIED_DECIMALS = [6, 5, 4].freeze

    DECIMAL  = /\A-?\d{1,3}(?:\.\d+)?\z/
    MCPD     = /\A(\d{2,3})(\d\d|--)(\d\d|--)([NSEW])\z/i
    DMS      = /\A(\d{1,3})[°\s]+(\d{1,2})['′\s]*(?:(\d{1,2}(?:\.\d+)?)["″]?\s*)?([NSEW])\z/i
    STRIPPED = /\A-?\d{4,}\z/
    UTM_LIKE = /\A-?\d{4,}\.\d+\z/

    LIMITS = { lat: 90, lon: 180 }.freeze
    HEMISPHERES = { lat: %w[N S], lon: %w[E W] }.freeze

    # @param lat_raw [String, nil] the bank's latitude cell
    # @param lon_raw [String, nil] the bank's longitude cell
    # @return [Array<Hash>] one entry per site (normally exactly one), each
    #   with +:decimal_latitude+, +:decimal_longitude+ (Float or nil) and
    #   +:coordinate_format+; plus +:multi_site+ ("2 of 3") for split cells
    def self.parse_pair(lat_raw, lon_raw)
      lat_s = lat_raw.to_s.strip
      lon_s = lon_raw.to_s.strip
      return parse_multi(lat_s, lon_s) if lat_s.include?(';') || lon_s.include?(';')

      [parse_single_pair(lat_s, lon_s)]
    end

    def self.parse_multi(lat_s, lon_s)
      lats = lat_s.split(';', -1).map(&:strip)
      lons = lon_s.split(';', -1).map(&:strip)
      return [failed('unparseable')] unless lats.size == lons.size

      pairs = lats.zip(lons).reject { |a, b| a.empty? && b.empty? }
      pairs.each_with_index.map do |(a, b), i|
        parse_single_pair(a, b).merge(multi_site: "#{i + 1} of #{pairs.size}")
      end
    end

    def self.parse_single_pair(lat_s, lon_s)
      lat = parse_value(lat_s, :lat)
      lon = parse_value(lon_s, :lon)
      return infer_stripped(lat, lon) if lat[:format] == 'stripped' || lon[:format] == 'stripped'
      return failed(failure_format(lat, lon)) unless lat[:value] && lon[:value]

      format = lat[:format] == lon[:format] ? lat[:format] : "#{lat[:format]} / #{lon[:format]}"
      point(lat[:value], lon[:value], format)
    end

    # Reads one cell on its own. Stripped decimals come back unresolved
    # (+:int+ only) - they can only be placed together with their partner.
    def self.parse_value(str, axis)
      return { format: 'missing' } if str.empty? || str.match?(/\A-+\z/)
      return parse_decimal(str, axis) if str.match?(DECIMAL)
      return { int: Integer(str, 10), format: 'stripped' } if str.match?(STRIPPED)
      return { format: 'utm_unknown_zone' } if str.match?(UTM_LIKE)

      parse_sexagesimal(str, axis) || { format: 'unparseable' }
    end

    def self.parse_decimal(str, axis)
      value = Float(str)
      value.abs <= LIMITS[axis] ? { value: value, format: 'decimal' } : { format: 'unparseable' }
    end

    # Degrees/minutes/seconds in MCPD or spaced form; nil if neither matches.
    def self.parse_sexagesimal(str, axis)
      if (match = MCPD.match(str))
        return sexagesimal(match, axis, match[3] == '--' ? 'mcpd_dm' : 'mcpd_dms')
      end

      match = DMS.match(str)
      match && sexagesimal(match, axis, 'dms')
    end

    # A missing MCPD part ("--") or missing seconds (nil) counts as 0:
    # '--'.to_i, '--'.to_f and nil.to_f are all zero.
    def self.sexagesimal(match, axis, format)
      deg = match[1].to_i
      min = match[2].to_i
      sec = match[3].to_f
      hemisphere = match[4].upcase
      return { format: 'unparseable' } unless valid_sexagesimal?(deg, min, sec, hemisphere, axis)

      value = deg + (min / 60.0) + (sec / 3600.0)
      { value: %w[S W].include?(hemisphere) ? -value : value, format: format }
    end

    def self.valid_sexagesimal?(deg, min, sec, hemisphere, axis)
      HEMISPHERES[axis].include?(hemisphere) && min < 60 && sec < 60 && deg <= LIMITS[axis]
    end

    def self.infer_stripped(lat, lon)
      lat_options = candidates(lat)
      lon_options = candidates(lon)
      matches = lat_options.product(lon_options).select do |la, lo|
        REGIONS.any? { |r| r[:lat].cover?(la) && r[:lon].cover?(lo) }
      end.uniq
      return failed('stripped_decimal_unresolved') unless matches.size == 1

      point(*matches.first, 'stripped_decimal_inferred')
    end

    def self.candidates(parsed)
      return [parsed[:value]] if parsed[:value]
      return [] unless parsed[:format] == 'stripped'

      IMPLIED_DECIMALS.map { |d| (parsed[:int].to_f / (10**d)).round(d) }
    end

    def self.failure_format(lat, lon)
      formats = [lat[:format], lon[:format]]
      return 'utm_unknown_zone' if formats.include?('utm_unknown_zone')
      return 'missing' if formats.all?('missing')

      'unparseable'
    end

    def self.point(lat, lon, format)
      { decimal_latitude: lat.round(6), decimal_longitude: lon.round(6), coordinate_format: format }
    end

    def self.failed(format)
      { decimal_latitude: nil, decimal_longitude: nil, coordinate_format: format }
    end

    private_class_method :parse_multi, :parse_single_pair, :parse_value, :parse_decimal, :parse_sexagesimal,
                         :sexagesimal, :valid_sexagesimal?, :infer_stripped, :candidates, :failure_format,
                         :point, :failed
  end
end

require 'dbf'
require_relative 'geometry'
require_relative 'selection'
require_relative 'unsupported'

module MapLayers
  # Reads the polygons of an ESRI shapefile (.shp, with its .dbf of
  # attributes), one record at a time.
  #
  # The geometry is read by hand, and the attributes with the dbf gem. We
  # looked at rgeo-shapefile, but it builds every record's full geometry
  # before anything can be looked at. MITECO's Natura 2000 shapefile is
  # 193 MB, and a few points need only the sites near them. So we read each
  # record's 44-byte header (shape type, bounding box, counts) first, and
  # skip the rest of the record when its box is far from the points. Only
  # records near the points are decoded. They are yielded one by one, so a
  # caller that tests each polygon and lets it go holds one polygon at a
  # time (see PointIndex), whatever the size of the file.
  #
  # Shape types: Polygon (5), PolygonZ (15) and PolygonM (25); the Z and M
  # values that follow the points are ignored. Null shapes (0) are skipped.
  # Points and lines have no inside, so such files raise Unsupported.
  #
  # Spec: ESRI Shapefile Technical Description, July 1998.
  class Shapefile
    include Enumerable

    POLYGON_TYPES = [5, 15, 25].freeze
    NAMES = { 1 => 'point', 3 => 'line', 8 => 'multipoint', 11 => 'point', 13 => 'line', 18 => 'multipoint',
              21 => 'point', 23 => 'line', 28 => 'multipoint', 31 => 'multipatch' }.freeze
    FILE_CODE = 9994
    # Record content up to the points: type, box, number of parts and points.
    RECORD_HEAD = 44

    # What a .cpg file may say, as Ruby encodings.
    CODE_PAGES = {
      'utf-8' => 'UTF-8', 'utf8' => 'UTF-8', '65001' => 'UTF-8',
      '1252' => 'Windows-1252', 'ansi 1252' => 'Windows-1252', 'cp1252' => 'Windows-1252',
      'windows-1252' => 'Windows-1252',
      'iso-8859-1' => 'ISO-8859-1', 'iso8859-1' => 'ISO-8859-1', '8859_1' => 'ISO-8859-1', '88591' => 'ISO-8859-1',
      'latin1' => 'ISO-8859-1'
    }.freeze

    # How the .dbf's text is encoded, never guessed by a library:
    # 1. the .cpg file, when there is one and it names a known code page;
    # 2. else the code page byte in the .dbf header (byte 29), when set;
    # 3. else the bytes themselves: strict UTF-8 if they are valid UTF-8,
    #    Windows-1252 if not (the usual export from Windows tools).
    # @param cpg [String, nil] the .cpg file's contents
    # @return [String] a Ruby encoding name
    def self.encoding(cpg, dbf_path)
      named = cpg.to_s.strip.downcase
      return CODE_PAGES[named] if CODE_PAGES.key?(named)

      code_page = DBF::ENCODINGS[format('%02x', File.binread(dbf_path, 1, 29).ord)]
      return code_page if code_page

      header_length = File.binread(dbf_path, 2, 8).unpack1('v')
      body = File.binread(dbf_path, nil, header_length).to_s.force_encoding(Encoding::UTF_8)
      body.valid_encoding? ? 'UTF-8' : 'Windows-1252'
    end

    # @param shp [String] path of the .shp
    # @param dbf [String] path of the .dbf
    # @param selection [Selection] attributes to keep, the filter, and the
    #   points' box in the layer's coordinates
    # @param encoding [String] of the .dbf's text (see Shapefile.encoding)
    def initialize(shp, dbf, selection, encoding:)
      @shp = shp
      @dbf = dbf
      @selection = selection
      @encoding = encoding
    end

    # Yields each Feature near the points that passes the filter.
    # @raise [ArgumentError] if the file is not a shapefile
    # @raise [Unsupported] if its shapes are not polygons
    def each(&)
      return enum_for(:each) unless block_given?

      File.open(@shp, 'rb') do |io|
        next unless polygons_near?(io.read(100))

        table = DBF::Table.new(@dbf, nil, @encoding)
        begin
          each_record(io, table, &)
        ensure
          table.close
        end
      end
    end

    private

    # Checks the main file header; false when the whole file is far from
    # the points (nothing in it can contain them).
    def polygons_near?(header)
      unless header&.bytesize == 100 && header[0, 4].unpack1('N') == FILE_CODE
        raise ArgumentError, "#{File.basename(@shp)} is not a shapefile"
      end

      type = header[32, 4].unpack1('V')
      unless type.zero? || POLYGON_TYPES.include?(type)
        raise Unsupported, "the shapefile holds #{NAMES.fetch(type, "type #{type}")} shapes, which have no inside"
      end

      @selection.near?(header[36, 32].unpack('E4'))
    end

    def each_record(io, table)
      index = 0
      while (record_header = io.read(8)) && record_header.bytesize == 8
        length = record_header.unpack('NN').last * 2
        feature = record(io, length, table, index)
        yield feature if feature
        index += 1
      end
    end

    # One record: the Feature, or nil (null shape, far away, filtered out).
    # Leaves the file positioned at the next record.
    def record(io, length, table, index)
      head = io.read([length, RECORD_HEAD].min).to_s
      rest = length - head.bytesize
      bbox = head.bytesize == RECORD_HEAD && POLYGON_TYPES.include?(head[0, 4].unpack1('V')) && head[4, 32].unpack('E4')
      return skip(io, rest) unless bbox && @selection.near?(bbox)

      properties = attributes(table, index)
      return skip(io, rest) unless properties && @selection.wanted?(properties)

      Feature.new(@selection.kept(properties), rings(head, io.read(rest).to_s), bbox)
    end

    def skip(io, bytes)
      io.seek(bytes, IO::SEEK_CUR)
      nil
    end

    # The record's attributes as strings (nil for a deleted record).
    def attributes(table, index)
      record = table.record(index) or return
      record.attributes.slice(*@selection.attributes).transform_values { |value| text(value) }
    end

    def text(value)
      return value unless value.is_a?(String)

      value.encoding == Encoding::UTF_8 ? value : value.encode(Encoding::UTF_8)
    end

    # The rings as flat [x0, y0, x1, y1, ...] arrays: the points, cut where
    # each part starts.
    def rings(head, rest)
      parts_count, points_count = head[36, 8].unpack('VV')
      starts = rest[0, parts_count * 4].unpack('V*')
      xys = rest[parts_count * 4, points_count * 16].unpack('E*')
      starts.each_with_index.map do |start, i|
        stop = starts[i + 1] || points_count
        xys[(start * 2)...(stop * 2)]
      end
    end
  end
end

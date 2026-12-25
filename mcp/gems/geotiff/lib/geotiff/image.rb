require 'zlib'
require_relative 'lzw'

module Geotiff
  # An image's pixels, one block (strip or tile) at a time: where each block
  # lies in the file, and how to turn its bytes into numbers. Only the first
  # band (sample) of each pixel is read.
  class Image
    # Tags (TIFF 6.0 and the GeoTIFF/GDAL extensions) used here.
    WIDTH = 256
    HEIGHT = 257
    BITS = 258
    COMPRESSION = 259
    STRIP_OFFSETS = 273
    SAMPLES = 277
    ROWS_PER_STRIP = 278
    STRIP_BYTES = 279
    PLANAR = 284
    PREDICTOR = 317
    TILE_WIDTH = 322
    TILE_HEIGHT = 323
    TILE_OFFSETS = 324
    TILE_BYTES = 325
    SAMPLE_FORMAT = 339

    COMPRESSIONS = { 1 => :none, 5 => :lzw, 8 => :deflate, 32_946 => :deflate }.freeze
    COMPRESSION_NAMES = { 2 => 'CCITT', 6 => 'old JPEG', 7 => 'JPEG', 32_773 => 'PackBits', 34_887 => 'LERC',
                          34_925 => 'LZMA', 50_000 => 'Zstandard', 50_001 => 'WebP', 50_002 => 'JPEG XL' }.freeze
    # [sample format, bits] => [unpack directive little-endian, big-endian]
    CELL_TYPES = {
      [1, 8] => %w[C C], [2, 8] => %w[c c], [1, 16] => %w[S< S>], [2, 16] => %w[s< s>],
      [1, 32] => %w[L< L>], [2, 32] => %w[l< l>], [3, 32] => %w[e g], [3, 64] => %w[E G],
      [1, 64] => %w[Q< Q>], [2, 64] => %w[q< q>]
    }.freeze
    # A block bigger than this, uncompressed, is refused: protects memory
    # from a corrupt or hostile file.
    MAX_BLOCK_BYTES = 256 * 1024 * 1024

    attr_reader :width, :height, :block_width, :block_height, :cell_type

    # @param tags [Hash] from Directory#tags
    # @raise [Unsupported, Malformed]
    def initialize(source, tags, little_endian:)
      @source = source
      @little_endian = little_endian
      @width = first(tags, WIDTH) or raise Malformed, 'the image has no width'
      @height = first(tags, HEIGHT) or raise Malformed, 'the image has no height'
      read_layout(tags)
      read_encoding(tags)
    end

    # How many blocks across and down.
    def blocks_across
      (@width + @block_width - 1) / @block_width
    end

    # Which block holds a pixel, and where in it: [block, column, row].
    def locate(col, row)
      [((row / @block_height) * blocks_across) + (col / @block_width), col % @block_width, row % @block_height]
    end

    # Where a block lies in the file: [offset, length].
    def block_range(index)
      [@offsets[index], @byte_counts[index]]
    end

    # One block's cells, row by row (a block's rows are block_width long,
    # also at the right edge, where tiles are padded).
    # @return [Array<Numeric>]
    def block(index)
      offset = @offsets[index]
      length = @byte_counts[index]
      raise Malformed, "block #{index} is missing" if offset.nil? || length.nil?

      rows = block_rows(index)
      expected = @block_width * rows * @samples * @bytes
      return Array.new(@block_width * rows, 0) if length.zero? # a sparse file's empty block

      raw = decompress(@source.read(offset, length), expected)
      raise Malformed, "block #{index} is shorter than its size says" if raw.bytesize < expected

      cells(unpredict(raw.byteslice(0, expected), rows))
    end

    private

    def first(tags, tag)
      Array(tags[tag]).first
    end

    def read_layout(tags)
      if tags[TILE_WIDTH]
        @block_width = first(tags, TILE_WIDTH)
        @block_height = first(tags, TILE_HEIGHT)
        @offsets = tags[TILE_OFFSETS]
        @byte_counts = tags[TILE_BYTES]
        @tiled = true
      else
        @block_width = @width
        @block_height = [first(tags, ROWS_PER_STRIP) || @height, @height].min
        @offsets = tags[STRIP_OFFSETS]
        @byte_counts = tags[STRIP_BYTES]
        @tiled = false
      end
      raise Malformed, 'the image says nothing about where its pixels are' unless @offsets && @byte_counts
      raise Malformed, 'the image has blocks of no size' unless @block_width.positive? && @block_height.positive?
    end

    def read_encoding(tags)
      read_compression(tags)
      read_bands(tags)
      read_cell_type(tags)
      return unless @block_width * @block_height * @samples * @bytes > MAX_BLOCK_BYTES

      raise Unsupported, 'the image is stored in blocks too large to read safely'
    end

    def read_compression(tags)
      code = first(tags, COMPRESSION) || 1
      @compression = COMPRESSIONS[code] or
        raise Unsupported, "#{COMPRESSION_NAMES.fetch(code, "compression #{code}")} compression is not supported"
      @predictor = first(tags, PREDICTOR) || 1
      raise Unsupported, "predictor #{@predictor} is not supported" unless [1, 2, 3].include?(@predictor)
    end

    def read_bands(tags)
      @samples = first(tags, SAMPLES) || 1
      if @samples > 1 && (first(tags, PLANAR) || 1) == 2
        raise Unsupported, 'bands stored separately (planar configuration 2) are not supported'
      end

      bits = Array(tags[BITS]).uniq
      raise Unsupported, 'bands of different sizes are not supported' if bits.size > 1

      @bits = bits.first || 1
    end

    def read_cell_type(tags)
      format = first(tags, SAMPLE_FORMAT) || 1
      @cell_type = [format, @bits]
      directives = CELL_TYPES[@cell_type] or
        raise Unsupported, "cells of #{@bits} bits in sample format #{format} are not supported"
      @bytes = @bits / 8
      @directive = @little_endian ? directives[0] : directives[1]
      return unless @predictor == 3
      raise Unsupported, 'the floating point predictor on integer cells is not supported' unless format == 3

      @directive = directives[1] # the predictor's output is big-endian whatever the file's byte order
    end

    # Strips at the bottom may be shorter; tiles are always full.
    def block_rows(index)
      return @block_height if @tiled

      [@block_height, @height - (index * @block_height)].min
    end

    def decompress(data, expected)
      case @compression
      when :none then data
      when :deflate then inflate(data, expected)
      when :lzw then Lzw.decode(data, expected)
      end
    end

    def inflate(data, expected)
      inflater = Zlib::Inflate.new
      out = String.new(capacity: expected, encoding: Encoding::BINARY)
      (0...data.bytesize).step(65_536) do |at|
        out << inflater.inflate(data.byteslice(at, 65_536))
        raise Malformed, 'a block decompresses to more than expected' if out.bytesize > expected * 2
      end
      out
    rescue Zlib::Error => e
      raise Malformed, "a block could not be decompressed (#{e.message})"
    ensure
      inflater&.close
    end

    # Predictor 2 stores each cell as the difference from the one to its
    # left; predictor 3 (floating point) also splits each row's bytes by
    # significance. Both are undone row by row.
    def unpredict(raw, rows)
      case @predictor
      when 1 then raw
      when 2 then horizontal(raw, rows)
      when 3 then floating(raw, rows)
      end
    end

    def horizontal(raw, rows)
      unsigned = { 1 => 'C', 2 => @little_endian ? 'S<' : 'S>', 4 => @little_endian ? 'L<' : 'L>',
                   8 => @little_endian ? 'Q<' : 'Q>' }.fetch(@bytes)
      values = raw.unpack("#{unsigned}*")
      mask = (1 << @bits) - 1
      stride = @block_width * @samples
      rows.times do |r|
        base = r * stride
        (@samples...stride).each do |i|
          values[base + i] = (values[base + i] + values[base + i - @samples]) & mask
        end
      end
      values.pack("#{unsigned}*")
    end

    # Adobe's floating point predictor (TIFF Technical Note 3): in each row
    # the bytes were differenced one by one, after being reordered so that
    # all the cells' most significant bytes come first. The result is
    # big-endian whatever the file's byte order.
    def floating(raw, rows)
      cells = @block_width * @samples
      row_bytes = cells * @bytes
      out = String.new(capacity: raw.bytesize, encoding: Encoding::BINARY)
      rows.times do |r|
        bytes = raw.byteslice(r * row_bytes, row_bytes).bytes
        (1...row_bytes).each { |i| bytes[i] = (bytes[i] + bytes[i - 1]) & 0xFF }
        row = Array.new(row_bytes)
        cells.times do |c|
          @bytes.times { |b| row[(c * @bytes) + b] = bytes[(b * cells) + c] }
        end
        out << row.pack('C*')
      end
      out
    end

    # The first band of each pixel.
    def cells(raw)
      values = raw.unpack("#{@directive}*")
      @samples == 1 ? values : values.each_slice(@samples).map(&:first)
    end
  end
end

module Geotiff
  # The file header and an image's tags (its Image File Directory, IFD):
  # classic TIFF or BigTIFF, little-endian ("II") or big-endian ("MM").
  # Only the first image is read; later ones in a cloud-optimised GeoTIFF
  # are its overviews (lower resolutions), not needed to read values.
  class Directory
    # TIFF field types: [bytes per value, unpack directive for little-endian, for big-endian].
    TYPES = {
      1 => [1, 'C', 'C'], 2 => [1, 'a', 'a'], 3 => [2, 'v', 'n'], 4 => [4, 'V', 'N'],
      5 => [8, 'V2', 'N2'], 6 => [1, 'c', 'c'], 7 => [1, 'C', 'C'], 8 => [2, 's<', 's>'],
      9 => [4, 'l<', 'l>'], 10 => [8, 'l<2', 'l>2'], 11 => [4, 'e', 'g'], 12 => [8, 'E', 'G'],
      16 => [8, 'Q<', 'Q>'], 17 => [8, 'q<', 'q>'], 18 => [8, 'Q<', 'Q>']
    }.freeze
    RATIONALS = [5, 10].freeze

    attr_reader :little_endian, :big_tiff

    # @param source [#read] see Source
    # @raise [Malformed] if it is not a TIFF
    def initialize(source)
      @source = source
      header = source.read(0, 16)
      raise Malformed, 'not a TIFF file (too short)' if header.bytesize < 8

      @little_endian = byte_order(header[0, 2])
      version = unpack(header[2, 2], 'v', 'n')
      @big_tiff = version == 43
      raise Malformed, "not a TIFF file (version #{version})" unless [42, 43].include?(version)

      @first = @big_tiff ? unpack(header[8, 8], 'Q<', 'Q>') : unpack(header[4, 4], 'V', 'N')
    end

    # The first image's tags: {tag number => value}. A value is an Array of
    # numbers, or a String for ASCII tags; rationals become Floats.
    # @return [Hash{Integer => Array, String}]
    def tags
      @tags ||= read_ifd(@first)
    end

    # Unpacks one value with the directive for the file's byte order.
    def unpack(bytes, little, big)
      bytes.unpack1(@little_endian ? little : big)
    end

    private

    def byte_order(mark)
      case mark
      when 'II' then true
      when 'MM' then false
      else raise Malformed, 'not a TIFF file (no byte order mark)'
      end
    end

    def read_ifd(offset)
      count_size, entry_size = @big_tiff ? [8, 20] : [2, 12]
      count = entry_count(offset, count_size)

      entries = @source.read(offset + count_size, count * entry_size)
      raise Malformed, 'the image directory is cut short' if entries.bytesize < count * entry_size

      (0...count).to_h { |i| entry(entries.byteslice(i * entry_size, entry_size)) }
    end

    # How many tags the directory at +offset+ holds.
    def entry_count(offset, size)
      bytes = @source.read(offset, size)
      count = size == 8 ? unpack(bytes, 'Q<', 'Q>') : unpack(bytes, 'v', 'n')
      raise Malformed, 'the image directory is empty or unreadable' unless count&.between?(1, 4096)

      count
    end

    # One entry: [tag, value]. Values of up to 4 bytes (8 in BigTIFF) are
    # stored in the entry itself; longer ones elsewhere, at an offset.
    def entry(bytes)
      tag = unpack(bytes[0, 2], 'v', 'n')
      type = unpack(bytes[2, 2], 'v', 'n')
      count, inline = if @big_tiff
                        [unpack(bytes[4, 8], 'Q<', 'Q>'), bytes[12, 8]]
                      else
                        [unpack(bytes[4, 4], 'V', 'N'), bytes[8, 4]]
                      end
      size, little, big = TYPES[type]
      return [tag, nil] unless size # a type this reader does not know: the tag is skipped

      length = size * count
      data = length <= inline.bytesize ? inline : @source.read(offset_of(inline), length)
      [tag, decode(data.byteslice(0, length), type, count, little, big)]
    end

    def offset_of(inline)
      @big_tiff ? unpack(inline, 'Q<', 'Q>') : unpack(inline, 'V', 'N')
    end

    def decode(data, type, count, little, big)
      return data.unpack1("a#{count}").sub(/\0.*\z/m, '') if type == 2

      directive = @little_endian ? little : big
      if RATIONALS.include?(type)
        data.unpack("#{directive[0..-2]}#{count * 2}").each_slice(2).map { |n, d| d.zero? ? Float::NAN : n.fdiv(d) }
      else
        data.unpack("#{directive}#{count}")
      end
    end
  end
end

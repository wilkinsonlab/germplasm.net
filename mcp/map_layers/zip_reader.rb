require 'zlib'

module MapLayers
  # Reads members out of a zip file on disk, written by hand on Ruby's own
  # Zlib (no zip gem in the image). Publishers ship most map layers zipped:
  # a shapefile with its .dbf and .prj, or a GeoJSON file.
  #
  # How a zip file is laid out: each member's data is preceded by a small
  # "local header"; at the end of the file a "central directory" lists every
  # member (name, sizes, compression method, where its local header is),
  # and a final "end of central directory" record says where that list
  # starts. So we read the list from the end, then jump to the member we
  # want and inflate just that one, in chunks, straight to disk.
  #
  # Supported: members stored (method 0) or deflated (method 8), which is
  # what every common zip tool writes. Not supported: zip64 (files over
  # 4 GB) and encryption; both raise ArgumentError.
  class ZipReader
    # +compression+: 0 stored, 8 deflated. (Not +method+ or +size+, which
    # would hide Ruby's own Struct#method and Struct#size.)
    Entry = Struct.new(:name, :compression, :compressed_size, :full_size, :crc, :header_offset)

    END_OF_DIRECTORY = 0x06054b50
    DIRECTORY_ENTRY = 0x02014b50
    LOCAL_HEADER = 0x04034b50
    CHUNK = 1 << 16

    def initialize(path)
      @path = path
    end

    # @return [Array<Entry>] every member, directories left out
    def entries
      @entries ||= File.open(@path, 'rb') { |io| read_directory(io) }
    end

    # The member whose path ends with +name+ (so "a.shp" finds
    # "folder/a.shp"); case is ignored, as publishers are not consistent.
    # @return [Entry, nil]
    def find(name)
      wanted = name.downcase
      entries.find { |e| e.name.downcase == wanted } ||
        entries.find { |e| e.name.downcase.end_with?("/#{wanted}") }
    end

    # Writes one member to +to+, checking its CRC-32.
    # @raise [ArgumentError] for an unsupported member or a damaged file
    def extract(entry, to)
      File.open(@path, 'rb') do |io|
        io.seek(data_offset(io, entry))
        File.open(to, 'wb') { |out| copy(io, out, entry) }
      end
      to
    end

    private

    # The end-of-directory record is in the last 22 bytes, unless the zip
    # has a comment (up to 64 KB) after it; so search backwards.
    def read_directory(io)
      size = io.size
      tail_size = [size, 22 + 0xFFFF].min
      io.seek(size - tail_size)
      tail = io.read(tail_size)
      at = tail.rindex([END_OF_DIRECTORY].pack('V'))
      raise ArgumentError, 'not a zip file' unless at

      count, dir_size, dir_offset = tail[at + 10, 10].unpack('vVV')
      raise ArgumentError, 'zip64 files are not supported' if dir_offset == 0xFFFFFFFF || count == 0xFFFF

      io.seek(dir_offset)
      directory = io.read(dir_size)
      parse_directory(directory, count)
    end

    def parse_directory(directory, count)
      pos = 0
      entries = Array.new(count) do
        signature, flags, method, crc, compressed, size, name_len, extra_len, comment_len, offset =
          directory[pos, 46].unpack('V x4 v v x4 V V V v v v x8 V')
        raise ArgumentError, 'damaged zip directory' unless signature == DIRECTORY_ENTRY

        name = directory[pos + 46, name_len]
        name.force_encoding(flags.nobits?(0x800) ? 'IBM437' : 'UTF-8')
        pos += 46 + name_len + extra_len + comment_len
        Entry.new(name.encode('UTF-8', invalid: :replace, undef: :replace), method, compressed, size, crc,
                  offset)
      end
      entries.reject { |e| e.name.end_with?('/') }
    end

    # Where the member's data starts: after its local header, whose name
    # and extra field may differ in length from the directory's copy.
    def data_offset(io, entry)
      io.seek(entry.header_offset)
      signature, flags, name_len, extra_len = io.read(30).unpack('V x2 v x18 v v')
      raise ArgumentError, "damaged zip member #{entry.name}" unless signature == LOCAL_HEADER
      raise ArgumentError, "#{entry.name} is encrypted" if flags.anybits?(1)

      entry.header_offset + 30 + name_len + extra_len
    end

    def copy(io, out, entry)
      inflater = inflater_for(entry)
      left = entry.compressed_size
      crc = 0
      while left.positive?
        chunk = io.read([CHUNK, left].min)
        raise ArgumentError, "#{entry.name} is truncated" if chunk.nil?

        left -= chunk.bytesize
        data = inflater ? inflater.inflate(chunk) : chunk
        crc = Zlib.crc32(data, crc)
        out.write(data)
      end
      finish(inflater, out, crc, entry)
    end

    def inflater_for(entry)
      case entry.compression
      when 0 then nil
      # Negative window bits: raw deflate data, with no zlib header.
      when 8 then Zlib::Inflate.new(-Zlib::MAX_WBITS)
      else raise ArgumentError, "#{entry.name} uses compression method #{entry.compression}, not supported"
      end
    end

    def finish(inflater, out, crc, entry)
      if inflater
        rest = inflater.finish
        crc = Zlib.crc32(rest, crc)
        out.write(rest)
        inflater.close
      end
      raise ArgumentError, "#{entry.name} failed its checksum (damaged download?)" unless crc == entry.crc
    end
  end
end

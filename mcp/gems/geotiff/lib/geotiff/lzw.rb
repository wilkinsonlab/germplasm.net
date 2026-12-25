module Geotiff
  # LZW decompression as TIFF uses it (TIFF 6.0, section 13), for files
  # compressed that way. Ruby's standard library has deflate (Zlib) but not
  # LZW, and the gems found decode only 8-bit images, so this is hand-written.
  #
  # TIFF's LZW: codes are packed most significant bit first; they start at 9
  # bits and grow to at most 12; code 256 clears the table and 257 ends the
  # data; the width grows one code EARLY (when the next free code is 511,
  # 1023 or 2047, not 512...), unlike GIF's.
  module Lzw
    CLEAR = 256
    STOP = 257

    module_function

    # @param data [String] compressed bytes
    # @param limit [Integer] the most bytes expected out (a corrupt or hostile
    #   file cannot make it grow without bound)
    # @return [String] binary
    # @raise [ArgumentError] for data that is not valid TIFF LZW
    def decode(data, limit)
      out = String.new(capacity: limit, encoding: Encoding::BINARY)
      table = fresh_table
      width = 9
      previous = nil
      each_code(data) { width }.each do |code|
        case code
        when CLEAR
          table = fresh_table
          width = 9
          previous = nil
          next
        when STOP then break
        end
        entry = entry_for(table, code, previous)
        out << entry
        raise ArgumentError, 'LZW data decodes to more than expected' if out.bytesize > limit

        table << (previous + entry[0]) if previous
        previous = entry
        width = next_width(table.size, width)
      end
      out
    end

    # The string for +code+; the one case where it is not yet in the table
    # (KwKwK) is the previous string plus its own first byte.
    def entry_for(table, code, previous)
      return table[code] if code < table.size
      raise ArgumentError, 'invalid LZW code' unless previous && code == table.size

      previous + previous[0]
    end

    def next_width(size, width)
      return width if width == 12

      size + 1 >= (1 << width) ? width + 1 : width
    end

    # Codes 0-255 are the bytes; 256 and 257 are placeholders for CLEAR and STOP.
    def fresh_table
      Array.new(256) { |i| i.chr(Encoding::BINARY) } + [nil, nil]
    end

    # Yields the code width before reading each code.
    def each_code(data)
      bytes = data.bytes
      Enumerator.new do |codes|
        buffer = 0
        bits = 0
        position = 0
        loop do
          width = yield
          while bits < width
            break if position >= bytes.size

            buffer = (buffer << 8) | bytes[position]
            position += 1
            bits += 8
          end
          break if bits < width

          bits -= width
          codes << ((buffer >> bits) & ((1 << width) - 1))
          buffer &= (1 << bits) - 1
        end
      end
    end
  end
end

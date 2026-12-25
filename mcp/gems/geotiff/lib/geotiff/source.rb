module Geotiff
  # Where a TIFF's bytes come from. A reader asks only for the pieces it
  # needs (the header, the tags, the blocks under the points), so a source
  # must answer read(offset, length) and nothing else. That lets the same
  # reader work on a file on disk, a String in memory, or a file on a web
  # server read with HTTP Range requests, without fetching all of it.
  module Source
    # A file on disk, read with positioned reads (no seeking, thread-safe).
    class File
      def initialize(path)
        @io = ::File.open(path, 'rb')
      end

      # @return [String] binary; shorter than +length+ only at the end of the file
      def read(offset, length)
        @io.pread(length, offset)
      rescue EOFError
        ''.b
      end

      def size
        @io.size
      end

      def close
        @io.close
      end
    end

    # A file on a web server, read piece by piece with HTTP Range requests,
    # so a 100 MB global raster costs only the few MB around the points.
    # The pieces fetched are kept (up to +max_bytes+), and #prefetch fetches
    # many blocks in few requests by merging those close together.
    class Http
      CHUNK = 65_536
      # Blocks less than this apart are fetched in one request (the bytes
      # between them are cheaper than another round trip).
      MERGE_GAP = 262_144
      MAX_SPAN = 64 * 1024 * 1024

      # What the server said about the file, for citing the version read.
      attr_reader :url, :requests, :last_modified, :etag

      # @param headers [Hash] extra request headers, e.g. a User-Agent naming your application
      def initialize(url, headers: {}, timeout: 120, max_bytes: 256 * 1024 * 1024)
        require 'net/http'
        require 'uri'
        @url = url
        @headers = headers
        @timeout = timeout
        @max_bytes = max_bytes
        @chunks = {} # chunk number => bytes, oldest first
        @requests = 0
      end

      def read(offset, length)
        return ''.b if length <= 0

        first = offset / CHUNK
        last = (offset + length - 1) / CHUNK
        missing = (first..last).reject { |n| @chunks.key?(n) }
        fetch_span(missing.first * CHUNK, ((missing.last + 1) * CHUNK) - 1) if missing.any?
        bytes = (first..last).map { |n| @chunks.fetch(n, ''.b) }.join
        bytes.byteslice(offset - (first * CHUNK), length) || ''.b
      end

      # Fetches these byte ranges, [[offset, length], ...], in as few
      # requests as sensible.
      def prefetch(ranges)
        spans(ranges).each do |first, last|
          missing = (first..last).reject { |n| @chunks.key?(n) }
          fetch_span(missing.first * CHUNK, ((missing.last + 1) * CHUNK) - 1) if missing.any?
        end
      end

      def size
        @size || (read(0, 1) && @size)
      end

      def close
        @chunks.clear
      end

      private

      # The chunks the ranges cover, as [first, last] spans, merged when
      # less than MERGE_GAP apart.
      def spans(ranges)
        chunks = ranges.reject { |_, length| length.zero? }
                       .map { |offset, length| [offset / CHUNK, (offset + length - 1) / CHUNK] }.sort
        chunks.each_with_object([]) do |(first, last), merged|
          if merged.any? && ((first - merged.last[1] - 1) * CHUNK) <= MERGE_GAP
            merged.last[1] = [merged.last[1], last].max
          else
            merged << [first, last]
          end
        end
      end

      def fetch_span(from, to)
        raise Error, "a single read of #{to - from + 1} bytes is too large" if to - from + 1 > MAX_SPAN

        body, total = get_range(from, to)
        @size = total if total
        (0...body.bytesize).step(CHUNK).each { |at| keep((from + at) / CHUNK, body.byteslice(at, CHUNK)) }
      end

      def keep(number, bytes)
        @chunks.delete(number)
        @chunks[number] = bytes
        @chunks.shift while @chunks.size * CHUNK > @max_bytes
      end

      def get_range(from, to, uri = URI(@url), hops = 0)
        @requests += 1
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                                       open_timeout: 30, read_timeout: @timeout) do |http|
          request = Net::HTTP::Get.new(uri)
          @headers.each { |name, value| request[name] = value }
          # The file's own bytes: a server allowed to compress may apply the range to the compressed stream.
          request['Accept-Encoding'] = 'identity'
          request['Range'] = "bytes=#{from}-#{to}"
          http.request(request)
        end
        return get_range(from, to, redirect(uri, response, hops), hops + 1) if response.is_a?(Net::HTTPRedirection)

        answer(uri, response)
      end

      def redirect(uri, response, hops)
        raise Error, "too many redirects for #{@url}" if hops >= 5

        URI.join(uri.to_s, response['Location'])
      end

      # A part of a compressed stream is not a part of the file.
      def check_encoding(uri, response)
        encoding = response['Content-Encoding'].to_s.strip.downcase
        return if encoding.empty? || encoding == 'identity'

        raise Unsupported, "#{uri.host} compressed its answer to HTTP Range requests (#{encoding}), so the file " \
                           'cannot be read in parts'
      end

      # [bytes, the file's total size or nil]
      def answer(uri, response)
        case response
        when Net::HTTPPartialContent
          check_encoding(uri, response)
          @last_modified ||= response['Last-Modified']
          @etag ||= response['ETag']
          [response.body.b, response['Content-Range'].to_s[%r{/(\d+)\z}, 1]&.to_i]
        when Net::HTTPRangeNotSatisfiable then [''.b, nil]
        when Net::HTTPOK
          raise Unsupported, "#{uri.host} does not answer HTTP Range requests, so the file cannot be read in parts"
        else
          raise Error, "#{uri.host} answered HTTP #{response.code} for #{@url}"
        end
      end
    end

    # Bytes already in memory.
    class Bytes
      def initialize(string)
        @bytes = string.b
      end

      def read(offset, length)
        @bytes.byteslice(offset, length) || ''.b
      end

      def size
        @bytes.bytesize
      end

      def close; end
    end
  end
end

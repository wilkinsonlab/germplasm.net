require 'fileutils'
require_relative 'http'

# Large-file downloads for the HTTP helper (map layers: zipped shapefiles of
# 100 MB and more), kept apart from the JSON calls in http.rb.
module Http
  module_function

  # Streams a file to disk, following redirects, without holding it in
  # memory. +headers+ may make the request conditional (If-None-Match,
  # If-Modified-Since): a 304 answer writes nothing. The body is written
  # next to +to+ and renamed when complete, so a failed download never
  # leaves half a file in its place. A brief failure is retried (see
  # Http.with_retries).
  # @param max_bytes [Integer, nil] give up beyond this size
  # @return [Net::HTTPResponse] the final answer (2xx, or 304)
  # @raise [Unavailable, Error]
  def download(url, to:, headers: {}, max_bytes: nil, timeout: TIMEOUT)
    uri = URI(url)
    MAX_REDIRECTS.times do
      response = with_retries { stream(uri, to, headers, max_bytes, timeout) }
      # 304 Not Modified is a 3xx too (a subclass of HTTPRedirection in
      # Net::HTTP), but there is nothing to follow.
      return response if response.is_a?(Net::HTTPNotModified) || !response.is_a?(Net::HTTPRedirection)

      uri += response['Location']
    end
    raise Error.new("#{uri.host} redirected more than #{MAX_REDIRECTS} times", status: 310)
  end

  def stream(uri, to, headers, max_bytes, timeout)
    get = Net::HTTP::Get.new(uri)
    get['Accept'] = '*/*'
    get['User-Agent'] = USER_AGENT
    headers.each { |name, value| get[name] = value }
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                        open_timeout: open_timeout(timeout), read_timeout: timeout) do |http|
      http.request(get) do |response|
        raise Error.new("#{uri.host} answered HTTP #{response.code}", status: response.code.to_i) \
          unless download_answer?(response)

        write_body(response, to, max_bytes, uri) if response.is_a?(Net::HTTPSuccess)
      end
    end
  rescue *UNAVAILABLE => e
    raise Unavailable, "#{uri.host} did not answer (#{e.class})"
  end

  # A file, "not modified", or a redirect that says where to go.
  def download_answer?(response)
    response.is_a?(Net::HTTPSuccess) || response.is_a?(Net::HTTPNotModified) ||
      (response.is_a?(Net::HTTPRedirection) && !response['Location'].nil?)
  end

  def write_body(response, to, max_bytes, uri)
    part = "#{to}.part#{Process.pid}"
    written = 0
    File.open(part, 'wb') do |out|
      response.read_body do |chunk|
        written += chunk.bytesize
        if max_bytes && written > max_bytes
          raise Error.new("#{uri.host}: the file is over #{max_bytes / 1_000_000} MB, more than this server " \
                          'accepts', status: 413)
        end

        out.write(chunk)
      end
    end
    File.rename(part, to)
  ensure
    FileUtils.rm_f(part)
  end
end

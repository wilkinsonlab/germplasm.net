require 'json'
require 'net/http'
require 'openssl'
require 'uri'

# HTTP for every outside service the sources call, on Ruby's own Net::HTTP
# (no HTTP gem to keep patched). Failures come in two kinds, so a tool can
# tell "the service is down" from "the service answered badly":
# - {Http::Unavailable}: no answer at all (timeout, DNS, refused connection);
# - {Http::Error}: an answer, but not a 2xx one, or not the JSON expected.
module Http
  class Error < StandardError
    attr_reader :status

    def initialize(message, status: nil)
      super(message)
      @status = status
    end
  end

  class Unavailable < Error; end

  # Names the project, so a service's operators can see who is calling and
  # find us (and let us through a bot filter) rather than guess.
  PROJECT_URL = 'https://github.com/wilkinsonlab/germplasm.net'.freeze
  USER_AGENT = "germplasm-net-mcp/#{File.read(File.expand_path('../VERSION', __dir__)).strip} (+#{PROJECT_URL})".freeze
  TIMEOUT = 30
  UNAVAILABLE = [Net::OpenTimeout, Net::ReadTimeout, SocketError, SystemCallError, OpenSSL::SSL::SSLError,
                 EOFError].freeze

  module_function

  # @param params [Hash] an Array value becomes a repeated parameter
  #   (+a=1&a=2+, as GBIF expects)
  # @return [Object] the parsed JSON body
  def get_json(url, params = {}, timeout: TIMEOUT)
    parse(get(url, params, accept: 'application/json', timeout: timeout))
  end

  # @return [String] the body, as text
  def get_text(url, params = {}, accept: '*/*', timeout: TIMEOUT)
    get(url, params, accept: accept, timeout: timeout).body.to_s
  end

  # @param body [Object] sent as JSON
  # @return [Object] the parsed JSON body
  def post_json(url, body, timeout: TIMEOUT)
    uri = URI(url)
    post = Net::HTTP::Post.new(uri)
    post['Content-Type'] = 'application/json'
    post.body = JSON.generate(body)
    parse(request(uri, post, timeout))
  end

  # @param form [Hash] sent as application/x-www-form-urlencoded
  # @param headers [Hash] e.g. Accept, Authorization
  # @return [Object] the parsed JSON body
  def post_form(url, form, headers: {}, timeout: TIMEOUT)
    uri = URI(url)
    post = Net::HTTP::Post.new(uri)
    post.set_form_data(form)
    headers.each { |name, value| post[name] = value }
    parse(request(uri, post, timeout))
  end

  # Stores +body+ at +url+ (e.g. a file in a WebDAV folder), with HTTP
  # Basic credentials when +user+ is given.
  # @return [Net::HTTPResponse] a 2xx response
  def put(url, body, content_type:, user: nil, password: nil, timeout: TIMEOUT)
    uri = URI(url)
    put = Net::HTTP::Put.new(uri)
    put['Content-Type'] = content_type
    put.basic_auth(user, password) if user
    put.body = body
    request(uri, put, timeout)
  end

  MAX_REDIRECTS = 5

  # Follows redirects (some services sit behind w3id.org), as browsers and
  # most HTTP clients do for GET.
  # @return [Net::HTTPResponse] a 2xx response
  def get(url, params, accept:, timeout:)
    uri = URI(url)
    pairs = params.flat_map { |key, value| Array(value).map { |v| [key.to_s, v.to_s] } }
    uri.query = [uri.query, URI.encode_www_form(pairs)].compact.reject(&:empty?).join('&') unless pairs.empty?
    MAX_REDIRECTS.times do
      get = Net::HTTP::Get.new(uri)
      get['Accept'] = accept
      response = request(uri, get, timeout, redirects: true)
      return response unless response.is_a?(Net::HTTPRedirection)

      uri += response['Location']
    end
    raise Error.new("#{uri.host} redirected more than #{MAX_REDIRECTS} times", status: 310)
  end

  # @param redirects [Boolean] also hand back a 3xx response that names
  #   where to go (for {get} to follow)
  # @return [Net::HTTPResponse] a 2xx response
  # @raise [Unavailable, Error]
  def request(uri, req, timeout, redirects: false)
    req['Accept'] ||= 'application/json'
    req['User-Agent'] = USER_AGENT
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                                   open_timeout: timeout, read_timeout: timeout) do |http|
      http.request(req)
    end
    return response if response.is_a?(Net::HTTPSuccess)
    return response if redirects && response.is_a?(Net::HTTPRedirection) && response['Location']

    raise Error.new("#{uri.host} answered HTTP #{response.code}", status: response.code.to_i)
  rescue *UNAVAILABLE => e
    raise Unavailable, "#{uri.host} did not answer (#{e.class})"
  end

  def parse(response)
    JSON.parse(response.body)
  rescue JSON::ParserError
    raise Error.new("#{response.uri&.host || 'the service'} did not answer with JSON", status: response.code.to_i)
  end
end

require_relative 'http'

# Public files in a Linked Data Platform folder (Virtuoso's WebDAV), for
# tools that keep what they found: records, answers and nanopubs. Files are
# written with this server's own LDP account and read back by URL.
#
# Settings (environment):
# - LDP_HOST: e.g. https://ldp.linkeddata.systems
# - LDP_USERNAME, LDP_PASSWORD: an account that may write to the folder
# - LDP_FOLDER: default /DAV/home/<LDP_USERNAME>/. It must be publicly
#   readable: the links go to users and their notebooks.
# Without host and username, nothing is saved and tools say so.
module LdpStore
  TIMEOUT = 60

  module_function

  def host
    ENV.fetch('LDP_HOST', '').strip.chomp('/')
  end

  def username
    ENV.fetch('LDP_USERNAME', '').strip
  end

  def folder
    path = ENV.fetch('LDP_FOLDER', '').strip
    path = "/DAV/home/#{username}/" if path.empty?
    "/#{path.delete_prefix('/').chomp('/')}/"
  end

  def configured?
    !host.empty? && !username.empty?
  end

  # @return [String] the public URL of the folder
  def folder_url
    "#{host}#{folder}"
  end

  # @return [String] where the file is (or will be)
  def url_for(name)
    "#{folder_url}#{name}"
  end

  # @return [String] the file's URL
  # @raise [Http::Error] if the LDP refuses it
  def put(name, body, content_type)
    response = Http.put(url_for(name), body, content_type: content_type, user: username,
                                             password: ENV.fetch('LDP_PASSWORD', ''), timeout: TIMEOUT)
    response['Location'] || url_for(name)
  end

  # @return [Object] a saved JSON file, parsed
  # @raise [Http::Error] status 404 if there is none
  def get_json(name)
    Http.get_json(url_for(name))
  end

  # @return [String] a saved text file (CSV), decoded as the UTF-8 it was
  #   written in, whatever charset the LDP declares (or not)
  # @raise [Http::Error] status 404 if there is none
  def get_text(name)
    text = Http.get_text(url_for(name)).dup.force_encoding(Encoding::UTF_8)
    raise Http::Error, "#{name} is not UTF-8 text" unless text.valid_encoding?

    text.delete_prefix("\uFEFF")
  end
end

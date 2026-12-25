module Maps
  # Under /mcp/ so the vps80 proxy, which routes /mcp, needs nothing (as for /mcp/tools/).
  PATH = '/mcp/maps/'.freeze

  module_function

  # This server's public address (PUBLIC_URL), as for the charts.
  def base_url
    ENV.fetch('PUBLIC_URL', '').strip.chomp('/')
  end

  # The map page of a saved result; nil without PUBLIC_URL.
  def url(key)
    return if base_url.empty? || key.to_s.empty?

    "#{base_url}#{PATH}#{key}"
  end

  # A tool's files with the map page's link added, when they were saved.
  # (The page is a view of the saved files, so it is not one of them, and
  # the nanopub does not list it.)
  def with_link(files)
    return files unless files.is_a?(Hash) && files['key'] && !files.key?('error')

    link = url(files['key'])
    link ? files.merge('map' => link) : files
  end
end

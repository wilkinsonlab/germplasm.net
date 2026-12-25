# Loads the MCP core and every source's tools.
#
# One folder per data source: its client.rb talks to the source; the other
# files are its tools (each registers itself when it loads) and any helpers
# they share. To add a source, make its folder and add its name here.
require_relative 'core/http'
require_relative 'core/server'

SOURCES = %w[wfo flair_gg gbif inaturalist germplasm_bank_utilities map_layers elc].freeze

SOURCES.each do |source|
  Dir[File.join(__dir__, source, '*.rb')].each { |file| require file }
end

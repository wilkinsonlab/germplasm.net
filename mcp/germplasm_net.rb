# Loads the MCP core and every source's tools.
#
# One folder per data source: its client.rb talks to the source, and each
# other file in the folder is one tool (registered when it loads). To add a
# source, make its folder and add its name here.
require_relative 'core/http'
require_relative 'core/server'

SOURCES = %w[wfo].freeze

SOURCES.each do |source|
  Dir[File.join(__dir__, source, '*.rb')].each { |file| require file }
end

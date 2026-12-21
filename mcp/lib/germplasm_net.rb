# Loads the MCP layer and every tool. A tool registers itself when its file
# is loaded, so adding one means adding its file to lib/mcp/tools/.
require_relative 'http'
require_relative 'mcp/server'
Dir[File.join(__dir__, 'mcp', 'tools', '*.rb')].each { |file| require file }

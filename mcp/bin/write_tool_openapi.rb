#!/usr/bin/env ruby
# Writes one OpenAPI document per MCP tool (see core/tool_openapi.rb) into a
# folder, named <tool>.json. They are the dcat:endpointDescription of the
# tools' DCAT records, in the Lean FDP Germplasm-NET/germplasm-net-tools
# (fdp/openapi/). Run it at every release that changes a tool, then commit
# the files there:
#
#   ruby bin/write_tool_openapi.rb ../../germplasm-net-tools/fdp/openapi
#
# The public address defaults to production's; pass a second argument to
# change it (e.g. http://localhost:4568).
require 'fileutils'
require_relative '../germplasm_net'
require_relative '../core/tool_openapi'

out_dir = ARGV[0] or abort 'usage: write_tool_openapi.rb OUT_DIR [PUBLIC_URL]'
public_url = ARGV[1] || 'https://vp.linkeddata.systems'
FileUtils.mkdir_p(out_dir)

Mcp::Tool.registry.reject { |t| t.name.nil? }.sort_by(&:tool_name).each do |tool|
  doc = Mcp::ToolOpenapi.document(tool.definition, public_url: public_url, examples: tool.examples,
                                                   server_version: Mcp::Server::VERSION,
                                                   protocol_version: Mcp::Server::SUPPORTED_VERSIONS.first)
  path = File.join(out_dir, "#{tool.tool_name}.json")
  File.write(path, "#{JSON.pretty_generate(doc)}\n")
  puts path
end

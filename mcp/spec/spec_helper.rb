ENV['APP_ENV'] = 'test'
ENV.delete('MCP_TOKEN')

require 'rack/test'
require 'rspec'
require 'webmock/rspec'
require_relative '../app'

WebMock.disable_net_connect!

module RSpecMixin
  include Rack::Test::Methods

  def app
    App
  end
end

RSpec.configure do |config|
  config.include RSpecMixin
  config.formatter = :documentation
  config.order = :random
  Kernel.srand config.seed

  # The server's [MCP] log lines; a spec that checks them uses output(...).to_stderr.
  config.around do |example|
    original = $stderr
    $stderr = StringIO.new
    example.run
  ensure
    $stderr = original
  end
end

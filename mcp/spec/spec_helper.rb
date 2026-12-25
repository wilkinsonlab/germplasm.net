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

  # Runs the block with these environment variables (nil unsets one), then
  # puts them back.
  def with_env(settings)
    saved = settings.keys.to_h { |k| [k, ENV.fetch(k, nil)] }
    settings.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end

RSpec.configure do |config|
  config.include RSpecMixin
  config.formatter = :documentation
  config.order = :random
  Kernel.srand config.seed

  # Snapshots are reused across calls (core/snapshot_cache.rb); never across examples.
  config.before { Mcp::SnapshotCache.clear }

  # A failed GET is retried after a short wait (Http.with_retries); specs do not wait.
  config.before { allow(Http).to receive(:pause) }

  # The server's [MCP] log lines; a spec that checks them uses output(...).to_stderr.
  config.around do |example|
    original = $stderr
    $stderr = StringIO.new
    example.run
  ensure
    $stderr = original
  end
end

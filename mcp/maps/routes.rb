require 'json'
require_relative '../core/saved_result'
require_relative 'field_export'
require_relative 'link'
require_relative 'lookup'
require_relative 'map_data'
require_relative 'unit_image'
require_relative 'window'

module Maps
  ASSETS = File.expand_path('assets', __dir__)
  KEY = '(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})'.freeze
  # Saved results never change, so what was built from one is kept (the
  # last few), for the page's second request and for reloads.
  class Cache
    def initialize(size)
      @size = size
      @entries = {}
      @mutex = Mutex.new
    end

    def fetch(key)
      found = @mutex.synchronize { @entries.delete(key)&.tap { |v| @entries[key] = v } }
      return found if found

      value = yield
      @mutex.synchronize do
        @entries[key] = value
        @entries.delete(@entries.keys.first) while @entries.size > @size
      end
      value
    end

    def clear
      @mutex.synchronize { @entries.clear }
    end
  end

  DATA = Cache.new(16)
  IMAGES = Cache.new(8)

  # The routes, registered on the app (app.rb): map pages are for people,
  # in a browser, so they are open like the charts (they show only files
  # that are already public in the LDP).
  module Routes
    CONTENT_TYPES = { 'js' => 'text/javascript', 'css' => 'text/css', 'png' => 'image/png',
                      'html' => 'text/html' }.freeze
    # The page loads only its own files, the IGN's and OpenStreetMap's map
    # tiles, and pictures it makes itself (blob:).
    POLICY = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " \
             "img-src 'self' data: blob: https://www.ign.es https://tile.openstreetmap.org; " \
             "connect-src 'self'; frame-ancestors 'self'; base-uri 'none'; form-action 'none'".freeze

    def self.registered(app)
      app.helpers Helpers
      app.get(%r{/mcp/maps/assets/([a-z0-9_-]+(?:/[a-z0-9_-]+)*\.(?:js|css|png))}) { |path| map_asset(path) }
      app.get(%r{/mcp/maps/?}) { map_lookup }
      app.get(%r{/mcp/maps/#{KEY}/?}) { |_key| map_page }
      app.get(%r{/mcp/maps/#{KEY}/data\.json}) { |key| map_data(key) }
      app.get(%r{/mcp/maps/#{KEY}/units\.png}) { |key| map_image(key) }
      app.get(%r{/mcp/maps/#{KEY}/field\.(gpx|kml)}) { |key, format| map_field(key, format) }
    end

    module Helpers
      def map_asset(path)
        file = File.expand_path(path, ASSETS)
        halt 404 unless file.start_with?("#{ASSETS}/") && File.file?(file)

        headers 'Cache-Control' => 'public, max-age=3600'
        content_type CONTENT_TYPES.fetch(File.extname(file).delete('.'))
        File.binread(file)
      end

      def map_page
        headers 'Content-Security-Policy' => POLICY, 'X-Robots-Tag' => 'noindex, nofollow',
                'Cache-Control' => 'public, max-age=300'
        content_type 'text/html; charset=utf-8'
        File.read(File.join(ASSETS, 'map.html'), encoding: 'UTF-8').gsub('{{VERSION}}', Mcp::Server::VERSION)
      end

      # The address of a result's map page, from its key (Lookup), as JSON;
      # errors as {"error": ...}, which the Virtual Platform shows its users.
      def map_lookup
        headers 'X-Robots-Tag' => 'noindex, nofollow', 'Cache-Control' => 'public, max-age=300'
        origin = App.cors_origin
        headers 'Access-Control-Allow-Origin' => origin unless origin.empty?
        content_type :json
        key = Lookup.key_from(params) or halt 400, JSON.generate('error' => Lookup::NO_KEY)
        base = Maps.base_url.empty? ? request.base_url : Maps.base_url
        JSON.generate(Lookup.answer(key, DATA.fetch(key) { MapData.build(key) }, base))
      rescue MapData::NotDrawable, Mcp::ToolError => e
        halt 404, JSON.generate('error' => e.message)
      rescue Mcp::SourceError, Http::Error => e
        warn "[maps] #{key}: #{e.message}"
        halt 503, JSON.generate('error' => 'the store of saved results did not answer; try again later')
      end

      def map_data(key)
        data = built(key)
        headers 'Cache-Control' => 'public, max-age=3600', 'X-Robots-Tag' => 'noindex, nofollow'
        content_type :json
        JSON.generate(data)
      end

      def map_image(key)
        data = built(key)
        raster = data['raster'] or halt 404, { 'Content-Type' => 'text/plain' }, 'this map has no grid to draw'
        png = IMAGES.fetch(key) do
          answer, = Mcp::SavedResult.load(raster['elc_key'], 'key')
          window = Window.new(Window.grid_of(answer), *raster['cells'])
          UnitImage.png(raster['elc_key'], window)
        end
        headers 'Cache-Control' => 'public, max-age=86400'
        content_type 'image/png'
        png
      rescue Http::Error, ArgumentError, MapLayers::Unsupported => e
        warn "[maps] #{key}: the ELC map could not be read: #{e.message}"
        halt 503, { 'Content-Type' => 'text/plain' }, 'the ELC map could not be read from the store of saved results'
      end

      def map_field(key, format)
        data = built(key)
        halt 404, { 'Content-Type' => 'text/plain' }, 'this map has no points' if data['points'].empty?

        headers 'Content-Disposition' => %(attachment; filename="gap-analysis-#{key[0, 8]}.#{format}"),
                'X-Robots-Tag' => 'noindex, nofollow'
        content_type format == 'gpx' ? 'application/gpx+xml' : 'application/vnd.google-earth.kml+xml'
        format == 'gpx' ? FieldExport.gpx(data) : FieldExport.kml(data)
      end

      # The page's data, once per key; the reasons a key cannot be drawn, as plain text.
      def built(key)
        DATA.fetch(key) { MapData.build(key) }
      rescue MapData::NotDrawable, Mcp::ToolError => e
        halt 404, { 'Content-Type' => 'text/plain' }, e.message
      rescue Mcp::SourceError, Http::Error => e
        warn "[maps] #{key}: #{e.message}"
        halt 503, { 'Content-Type' => 'text/plain' }, 'the store of saved results did not answer; try again later'
      end
    end
  end
end

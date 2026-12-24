require_relative 'spec_helper'

# Every place in this folder that names the release must name VERSION's
# (Mark, 2026-12-24, after the index's compose file was left on an old tag).
# The FLAIR-GG VP's compose file, which also deploys this server, lives in
# another repository: bump it in the same release.
RSpec.describe 'release version' do
  root = File.expand_path('..', __dir__)
  version = File.read(File.join(root, 'VERSION')).strip
  places = {
    'docker-compose.yml' => %r{image: markw/germplasm-net-mcp:(\S+)},
    'README.md' => /Status: \*\*(\S+), released/
  }

  places.each do |file, pattern|
    it "#{file} names #{version}" do
      expect(File.read(File.join(root, file))[pattern, 1]).to eq(version)
    end
  end
end

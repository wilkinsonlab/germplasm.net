# frozen_string_literal: false

require_relative '../spec_helper'

# Examples are real values from the BGV germplasm bank (2026-12-04), the
# first bank found mixing coordinate encodings.
RSpec.describe FlairGg::CoordinateParser do
  def one(lat, lon)
    points = described_class.parse_pair(lat, lon)
    expect(points.size).to eq(1)
    points.first
  end

  it 'passes plain decimals through' do
    expect(one('40.12', '-3.7')).to eq(decimal_latitude: 40.12, decimal_longitude: -3.7, coordinate_format: 'decimal')
  end

  it 'converts MCPD degrees+minutes, with 3-digit longitude degrees and W/S as negative' do
    expect(one('2822--N', '01650--W')).to eq(decimal_latitude: 28.366667, decimal_longitude: -16.833333,
                                             coordinate_format: 'mcpd_dm')
  end

  it 'accepts a lower-case hemisphere letter' do
    expect(one('3446--n', '00300--W')[:decimal_latitude]).to eq(34.766667)
  end

  it 'converts MCPD degrees+minutes+seconds' do
    expect(one('282215N', '0013042W')).to eq(decimal_latitude: 28.370833, decimal_longitude: -1.511667,
                                             coordinate_format: 'mcpd_dms')
  end

  it 'converts space-separated degrees minutes seconds' do
    expect(one('42 52 47.26N', '0 42 19.16W')).to eq(decimal_latitude: 42.879794, decimal_longitude: -0.705322,
                                                     coordinate_format: 'dms')
  end

  it 'reports mixed encodings in one row as latitude-format / longitude-format' do
    expect(one('2822--N', '-16.5')[:coordinate_format]).to eq('mcpd_dm / decimal')
  end

  describe 'decimals that lost their point' do
    it 'places the point so the site falls in mainland Spain (6 implied places)' do
      expect(one('36252800', '-5971337')).to eq(decimal_latitude: 36.2528, decimal_longitude: -5.971337,
                                                coordinate_format: 'stripped_decimal_inferred')
    end

    it 'uses the latitude to tell a Canary Islands longitude from a mainland one' do
      # -1629636 fits the mainland as -1.63 and the Canaries as -16.30; latitude 28.5 decides.
      expect(one('2851695', '-1629636')).to eq(decimal_latitude: 28.51695, decimal_longitude: -16.29636,
                                               coordinate_format: 'stripped_decimal_inferred')
    end

    it 'gives up rather than guess when two placements are both plausible' do
      # lat 38.2461; lon could be -0.33366 or -3.3366, both on land in Spain.
      expect(one('3824610', '-333660')).to eq(decimal_latitude: nil, decimal_longitude: nil,
                                              coordinate_format: 'stripped_decimal_unresolved')
    end
  end

  it 'refuses UTM metres, whose zone is unknown' do
    expect(one('4490257.06', '506296.77')[:coordinate_format]).to eq('utm_unknown_zone')
    expect(one('4490257.06', '506296.77')[:decimal_latitude]).to be_nil
  end

  it 'splits a cell listing several sites into one point per site' do
    points = described_class.parse_pair('39.807956; 39.780444', '2.793903; 3.3499')
    expect(points).to eq([
                           { decimal_latitude: 39.807956, decimal_longitude: 2.793903,
                             coordinate_format: 'decimal', multi_site: '1 of 2' },
                           { decimal_latitude: 39.780444, decimal_longitude: 3.3499,
                             coordinate_format: 'decimal', multi_site: '2 of 2' }
                         ])
  end

  it 'skips empty slots in a multi-site cell but keeps the pairs aligned' do
    points = described_class.parse_pair('39.921664; ; 39.780444', '3.055774; ; 3.3499')
    expect(points.map { |p| p[:decimal_longitude] }).to eq([3.055774, 3.3499])
  end

  it 'refuses a multi-site cell whose latitude and longitude lists differ in length' do
    expect(described_class.parse_pair('39.8; 39.7', '2.7')).to eq([{ decimal_latitude: nil, decimal_longitude: nil,
                                                                     coordinate_format: 'unparseable' }])
  end

  it 'marks missing and unreadable values' do
    expect(one('-', '-')[:coordinate_format]).to eq('missing')
    expect(one(nil, '')[:coordinate_format]).to eq('missing')
    expect(one('4255julN', '0062455W')[:coordinate_format]).to eq('unparseable')
  end

  it 'refuses a hemisphere on the wrong axis, out-of-range minutes, and out-of-range decimals' do
    expect(one('2822--E', '01650--W')[:coordinate_format]).to eq('unparseable')
    expect(one('2875--N', '01650--W')[:coordinate_format]).to eq('unparseable')
    expect(one('95.0', '10.0')[:coordinate_format]).to eq('unparseable')
  end
end

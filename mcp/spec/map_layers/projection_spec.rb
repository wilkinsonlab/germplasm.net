require_relative '../spec_helper'

# Points are put into a layer's coordinate system, read from its .prj. The
# expected eastings and northings are PROJ's (pyproj 3.8, PROJ 9.8,
# EPSG:4326 to EPSG:25830 and EPSG:32628), computed on 2026-12-25.
RSpec.describe MapLayers::Projection do
  utm30 = 'PROJCS["ETRS_1989_UTM_Zone_30N",GEOGCS["GCS_ETRS_1989",DATUM["D_ETRS_1989",' \
          'SPHEROID["GRS_1980",6378137.0,298.257222101]],PRIMEM["Greenwich",0.0],' \
          'UNIT["Degree",0.0174532925199433]],PROJECTION["Transverse_Mercator"],' \
          'PARAMETER["False_Easting",500000.0],PARAMETER["False_Northing",0.0],' \
          'PARAMETER["Central_Meridian",-3.0],PARAMETER["Scale_Factor",0.9996],' \
          'PARAMETER["Latitude_Of_Origin",0.0],UNIT["Meter",1.0]]'
  utm28 = utm30.sub('ETRS_1989_UTM_Zone_30N', 'WGS_1984_UTM_Zone_28N').sub('GCS_ETRS_1989', 'GCS_WGS_1984')
               .sub('D_ETRS_1989', 'D_WGS_1984')
               .sub('"GRS_1980",6378137.0,298.257222101', '"WGS_1984",6378137.0,298.257223563')
               .sub('"Central_Meridian",-3.0', '"Central_Meridian",-15.0')
  wgs84 = 'GEOGCS["GCS_WGS_1984",DATUM["D_WGS_1984",SPHEROID["WGS_1984",6378137.0,298.257223563]],' \
          'PRIMEM["Greenwich",0.0],UNIT["Degree",0.0174532925199433]]'

  {
    utm30 => [['Madrid', 40.4168, -3.7038, 440_290.4581, 4_474_257.3819],
              ['A Coruña', 43.3623, -8.4115, 61_480.3242, 4_815_289.6186],
              ['Cap de Creus', 42.319, 3.322, 1_021_048.9759, 4_704_590.4926],
              # 7.3 degrees from the central meridian: MITECO's zone 30 stretched over the Balearics
              ['Mahón (Menorca)', 39.8885, 4.2658, 1_121_510.1184, 4_440_728.3274],
              ['Cádiz', 36.5271, -6.2886, 205_543.7024, 4_047_447.0469]],
    utm28 => [['Santa Cruz de Tenerife', 28.4636, -16.2518, 377_445.2794, 3_149_197.5892],
              ['El Hierro', 27.7406, -18.02, 202_279.2934, 3_072_122.2403],
              ['Arrecife (Lanzarote)', 28.963, -13.5477, 641_512.3734, 3_204_754.9499]]
  }.each do |wkt, places|
    places.each do |name, lat, lon, easting, northing|
      it "puts #{name} where PROJ does in #{wkt[/PROJCS\["([^"]+)"/, 1]}, to the millimetre" do
        x, y = described_class.from_wkt(wkt).forward(lon, lat)
        expect(x).to be_within(0.001).of(easting)
        expect(y).to be_within(0.001).of(northing)
      end
    end
  end

  # Grids (GeoTIFF, WCS) name their system by EPSG code, not WKT. References from pyproj.
  {
    25_830 => ['Madrid, ETRS89 / UTM 30N', 40.4168, -3.7038, 440_290.4581, 4_474_257.3819],
    32_630 => ['Madrid, WGS 84 / UTM 30N', 40.4168, -3.7038, 440_290.4581, 4_474_257.382],
    32_721 => ['Montevideo, WGS 84 / UTM 21S', -34.9011, -56.1645, 576_333.3191, 6_137_606.0273],
    25_828 => ['Santa Cruz de Tenerife, ETRS89 / UTM 28N', 28.4636, -16.2518, 377_445.2794, 3_149_197.5891]
  }.each do |code, (place, lat, lon, easting, northing)|
    it "converts #{place} for EPSG:#{code} to within a millimetre" do
      x, y = described_class.from_epsg(code).forward(lon, lat)
      expect(x).to be_within(0.001).of(easting)
      expect(y).to be_within(0.001).of(northing)
    end
  end

  it 'knows longitude/latitude by EPSG code, and refuses codes it cannot convert' do
    expect(described_class.from_epsg(4326)).to eq(MapLayers::Projection::LonLat)
    expect(described_class.from_epsg('4258')).to eq(MapLayers::Projection::LonLat)
    expect { described_class.from_epsg(3035) }
      .to raise_error(MapLayers::Unsupported, 'the coordinate system EPSG:3035 is not supported yet')
  end

  it 'leaves longitude/latitude layers as they are' do
    projection = described_class.from_wkt(wgs84)
    expect(projection.forward(-3.7, 40.4)).to eq([-3.7, 40.4])
    expect(projection.box([-4, 40, -3, 41])).to eq([-4, 40, -3, 41])
  end

  it 'turns a box of longitudes and latitudes into one that holds all of it in metres' do
    projection = described_class.from_wkt(utm30)
    box = projection.box([-4.0, 40.0, -3.0, 41.0])
    corners = [[-4.0, 40.0], [-4.0, 41.0], [-3.0, 40.0], [-3.0, 41.0], [-3.5, 41.0]].map { |c| projection.forward(*c) }
    corners.each do |x, y|
      expect(x).to be_between(box[0], box[2])
      expect(y).to be_between(box[1], box[3])
    end
  end

  it 'does not convert points far from the central meridian, which cannot be in the layer' do
    expect(described_class.from_wkt(utm30).forward(120.0, 40.0)).to be_nil
    expect(described_class.from_wkt(utm30).box([100.0, 10.0, 110.0, 20.0])).to be_nil
  end

  it 'refuses other datums rather than shift points silently (ED50 is about 200 m away in Spain)' do
    ed50 = utm30.sub('D_ETRS_1989', 'D_European_1950')
    expect { described_class.from_wkt(ed50) }
      .to raise_error(MapLayers::Unsupported, /datum D_European_1950 are not supported yet/)
  end

  it 'refuses other projections, units, and a missing coordinate system' do
    lambert = utm30.sub('Transverse_Mercator', 'Lambert_Conformal_Conic')
    feet = utm30.sub('UNIT["Meter",1.0]', 'UNIT["Foot_US",0.3048006096012192]')
    expect { described_class.from_wkt(lambert) }.to raise_error(MapLayers::Unsupported, /Lambert_Conformal_Conic/)
    expect { described_class.from_wkt(feet) }.to raise_error(MapLayers::Unsupported, /not in metres/)
    expect { described_class.from_wkt('') }.to raise_error(MapLayers::Unsupported, /no coordinate system/)
  end
end

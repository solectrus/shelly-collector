require 'shelly_response_parser'

describe ShellyResponseParser do
  subject(:parser) { described_class.new(json) }

  describe '#solectrus_record' do
    subject(:solectrus_record) { parser.solectrus_record }

    let(:json) { read_json('shelly-plug-s-gen1') }

    it { is_expected.to be_a(SolectrusRecord) }

    it 'has an automatic id' do
      expect(solectrus_record.id).to eq(1)
    end

    it 'has a valid time' do
      expect(solectrus_record.time).to be > 1_700_000_000
    end
  end

  describe 'power values' do
    # The V1 cloud API wraps the same status that the device returns locally
    {
      'shelly-3em' => { power: 41.47, power_a: 33.59, power_b: 5.22, power_c: 2.66 },
      'shelly-em' => { power: 10.08, power_a: 3.63, power_b: 6.45 },
      'shelly-plug-s-gen1' => { power: 99.28, power_a: 99.28 },
      'shelly-plug-s-gen2' => { power: 0.0, power_a: 0.0, temp: 26.0 },
      'shelly-plug-s-gen3' => { power: 0.0, power_a: 0.0, temp: 34.9 },
      'shelly-pm-mini-gen3' => { power: 5.9 },
      'shelly-pro-3em' => { power: 17.092, power_a: 13.3, power_b: 5.0, power_c: -1.2, temp: 43.4 },
    }.each do |cassette, expected|
      it "reads #{cassette} from the device" do
        expect(payload(read_json(cassette))).to eq(expected)
      end

      it "reads #{cassette} from the V1 cloud API" do
        json = { 'data' => { 'device_status' => JSON.parse(read_json(cassette)) } }.to_json

        expect(payload(json)).to eq(expected)
      end
    end

    context 'when the cassette is a V1 cloud response' do
      {
        'shelly-cloud' => { power: 18.185, power_a: 13.2, power_b: 5.0, power_c: 0.0, temp: 46.0 },
        'shelly-plug-2' => { power: 134.63, power_a: 134.63 },
      }.each do |cassette, expected|
        it "reads the V1 cloud response in #{cassette}" do
          expect(payload(read_json(cassette))).to eq(expected)
        end
      end
    end

    it 'reads all channels of a 3EM in monophase profile' do
      json = {
        'em1:0' => { 'act_power' => 100.0 },
        'em1:1' => { 'act_power' => 200.0 },
        'em1:2' => { 'act_power' => 300.0 },
      }.to_json

      expect(payload(json)).to eq(power: 600.0, power_a: 100.0, power_b: 200.0, power_c: 300.0)
    end

    it 'reads all four channels' do
      json = (0..3).to_h { |i| ["switch:#{i}", { 'apower' => i + 1.0 }] }.to_json

      expect(payload(json)).to eq(power: 10.0, power_a: 1.0, power_b: 2.0, power_c: 3.0, power_d: 4.0)
    end

    it 'reads only the temperature of a sensor' do
      json = { 'temperature:0' => { 'tC' => 12.1 }, 'humidity:0' => { 'rh' => 50 } }.to_json

      expect(payload(json)).to eq(temp: 12.1)
    end

    it 'returns no record without power and temperature' do
      json = { 'sys' => { 'mac' => 'AABBCCDDEEFF' }, 'switch:0' => { 'output' => true } }.to_json

      expect(described_class.new(json).solectrus_record).to be_nil
    end

    def payload(json)
      described_class.new(json).solectrus_record.to_hash
    end
  end

  describe 'device_time source' do
    subject(:solectrus_record) { parser.solectrus_record }

    context 'when a V2 status carries both ts and a lagging sys.unixtime' do
      let(:json) do
        {
          'ts' => 1_780_895_614,
          'sys' => { 'unixtime' => 1_780_894_706 },
          'switch:0' => { 'apower' => 10.0 },
        }.to_json
      end

      it 'prefers the fresher cloud ts over sys.unixtime' do
        expect(solectrus_record.device_time).to eq(1_780_895_614)
      end
    end

    context 'when a Gen1 status carries _updated and a lagging unixtime' do
      let(:status) do
        {
          '_updated' => '2026-12-31 16:49:03',
          'unixtime' => 1_798_710_008,
          'meters' => [{ 'power' => 10.61 }],
        }
      end
      let(:json) { status.to_json }

      it 'prefers _updated, read as UTC' do
        expect(solectrus_record.device_time).to eq(Time.utc(2026, 12, 31, 16, 49, 3).to_i)
      end

      context 'when nested in a V1 response' do
        let(:json) { { 'data' => { 'device_status' => status } }.to_json }

        it 'prefers _updated, read as UTC' do
          expect(solectrus_record.device_time).to eq(Time.utc(2026, 12, 31, 16, 49, 3).to_i)
        end
      end

      context 'when _updated is not a time' do
        let(:json) { status.merge('_updated' => 'unknown').to_json }

        it 'falls back to unixtime' do
          expect(solectrus_record.device_time).to eq(1_798_710_008)
        end
      end
    end

    context 'when only sys.unixtime is present' do
      let(:json) do
        { 'sys' => { 'unixtime' => 1_780_894_706 }, 'switch:0' => { 'apower' => 10.0 } }.to_json
      end

      it 'falls back to sys.unixtime' do
        expect(solectrus_record.device_time).to eq(1_780_894_706)
      end
    end

    context 'when no timestamp is present' do
      let(:json) do
        { 'switch:0' => { 'apower' => 10.0 } }.to_json
      end

      it 'has no device_time' do
        expect(solectrus_record.device_time).to be_nil
      end
    end

    context 'when a Gen1 device without NTP sync reports unixtime 0' do
      let(:json) do
        { 'unixtime' => 0, 'meters' => [{ 'power' => 10.0 }] }.to_json
      end

      it 'treats unixtime 0 as missing' do
        expect(solectrus_record.device_time).to be_nil
      end
    end
  end

  describe 'power inversion' do
    let(:json) { read_json('shelly-plug-s-gen1') }

    context 'when invert_power is false' do
      subject(:parser) { described_class.new(json, invert_power: false) }

      it 'returns positive power value' do
        expect(parser.solectrus_record.power).to be > 0
      end
    end

    context 'when invert_power is true' do
      subject(:parser) { described_class.new(json, invert_power: true) }

      it 'returns negative power value' do
        original_power = described_class.new(json, invert_power: false).solectrus_record.power
        inverted_power = parser.solectrus_record.power

        expect(inverted_power).to eq(-original_power)
        expect(inverted_power).to be < 0
      end
    end
  end

  def read_json(cassette_name)
    cassette_path = VCR.configuration.cassette_library_dir + "/#{cassette_name}.yml"
    yaml_content = YAML.load_file(cassette_path)
    http_interactions = yaml_content['http_interactions']

    http_interactions.last.dig('response', 'body', 'string')
  end
end

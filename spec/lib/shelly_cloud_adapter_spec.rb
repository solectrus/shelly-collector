require 'shelly_cloud_adapter'
require 'config'

describe ShellyCloudAdapter do
  subject(:adapter) do
    described_class.new(config:)
  end

  let(:logger) { MemoryLogger.new }

  before do
    config.logger = logger
  end

  context 'with single device (V1 API)' do
    let(:config) { Config.from_env(shelly_host: nil) }

    describe '#connection' do
      subject { adapter.connection }

      it { is_expected.to be_a(Faraday::Connection) }

      it 'limits the time to wait' do
        expect(adapter.connection.options).to have_attributes(open_timeout: 10, timeout: 10)
      end
    end

    describe '#solectrus_record', vcr: 'shelly-cloud' do
      subject(:solectrus_record) { adapter.solectrus_record }

      # Cassette reports ts: 1781084534.02 - pretend "now" is right after it,
      # so the freshness guard treats the recorded data as current.
      before { allow(Time).to receive(:now).and_return(Time.at(1_781_084_540)) }

      it { is_expected.to be_a(SolectrusRecord) }

      it 'has an automatic id' do
        expect(solectrus_record.id).to eq(1)
      end

      it 'has values' do
        expect(solectrus_record.power).to be_a(Numeric)
        expect(solectrus_record.temp).to be_a(Numeric)
      end

      it 'has phase power' do
        expect(solectrus_record.power_a).to be_a(Numeric)
        expect(solectrus_record.power_b).to be_a(Numeric)
        expect(solectrus_record.power_c).to be_a(Numeric)
      end

      it 'prefers cloud timestamp (ts) over device sys.unixtime' do
        # V1 cassette has ts: 1781084534.02 and sys.unixtime: 1781082735
        expect(solectrus_record.device_time).to eq(1_781_084_534)
      end

      it 'handles errors' do
        allow(Faraday::Adapter).to receive(:new).and_raise(StandardError)

        solectrus_record
        expect(logger.error_messages).to include(/Error getting data from Shelly Cloud/)
      end
    end

    describe '#log_batch_results', vcr: 'shelly-cloud' do
      before do
        allow(Time).to receive(:now).and_return(Time.at(1_781_084_540))
        adapter.solectrus_records
      end

      it 'logs the record' do
        adapter.log_batch_results(1)

        expect(logger.success_messages).to include(/^#1 - /)
      end

      it 'annotates a skipped record' do
        adapter.log_batch_results(1, skipped_measurements: [config.device_configs.first.measurement])

        expect(logger.info_messages).to include(/^#1 - .*\[skipped\]$/)
        expect(logger.success_messages).to be_empty
      end
    end

    context 'with mocked API' do
      around do |example|
        VCR.turned_off { example.run }
      end

      let(:config) do
        Config.new(
          shelly_cloud_server: 'https://shelly-42-eu.shelly.cloud',
          shelly_auth_key: 'abcsecret',
          shelly_device_id: '1234567890',
          influx_host: 'localhost',
          influx_token: 'my-token',
          influx_org: 'my-org',
          influx_bucket: 'my-bucket',
          influx_measurement: 'meter_a',
        )
      end

      let(:status_request) do
        stub_request(:get, 'https://shelly-42-eu.shelly.cloud/device/status')
          .with(query: { 'id' => '1234567890', 'auth_key' => 'abcsecret' })
      end

      it 'skips the offline device' do
        status_request.to_return(
          status: 200,
          body: { isok: true, data: { online: false, device_status: {} } }.to_json,
          headers: { 'Content-Type' => 'application/json' },
        )

        records = adapter.solectrus_records
        expect(records).to be_empty
        expect(logger.warn_messages).to include(/1234567890 is offline/)
      end

      it 'skips a device without power and temperature' do
        status_request.to_return(
          status: 200,
          body: { isok: true, data: { online: true, device_status: { sys: {} } } }.to_json,
          headers: { 'Content-Type' => 'application/json' },
        )

        expect(adapter.solectrus_records).to eq([])
        expect(logger.warn_messages).to include(/1234567890: No power or temperature found/)
        expect(adapter.unreachable_reason).to be_nil
      end

      it 'is unreachable on a server error' do
        status_request.to_return(status: 500)

        expect(adapter.solectrus_records).to eq([])
        expect(logger.error_messages).to include('Error getting data from Shelly Cloud: HTTP 500')
        expect(adapter.unreachable_reason).to eq('HTTP 500')
      end
    end
  end

  context 'with multiple devices (V2 API)' do
    around do |example|
      VCR.turned_off { example.run }
    end

    # Mock status carries unixtime: 1_770_264_642 - pretend "now" is right after
    # it, so the freshness guard treats the mocked data as current.
    before { allow(Time).to receive(:now).and_return(Time.at(1_770_264_650)) }

    let(:config) do
      Config.new(
        shelly_cloud_server: 'https://shelly-42-eu.shelly.cloud',
        shelly_auth_key: 'abcsecret',
        shelly_device_id: 'device_aaa,device_bbb',
        influx_host: 'localhost',
        influx_token: 'my-token',
        influx_org: 'my-org',
        influx_bucket: 'my-bucket',
        influx_measurement: 'meter_a,meter_b',
      )
    end

    let(:batch_response) do
      [
        {
          'id' => 'device_aaa',
          'type' => 'SPEM-003CEBEU',
          'gen' => 'G2',
          'online' => 1,
          'status' => {
            'sys' => { 'mac' => 'AABBCCDDEEFF', 'unixtime' => 1_770_264_642 },
            'em:0' => { 'a_act_power' => 100.5, 'b_act_power' => 200.3, 'c_act_power' => 150.0, 'total_act_power' => 450.8 },
            'temperature:0' => { 'id' => 0, 'tC' => 42.5, 'tF' => 108.5 },
          },
        },
        {
          'id' => 'device_bbb',
          'type' => 'SHPLG-S',
          'gen' => 'G1',
          'online' => 1,
          'status' => {
            'sys' => { 'mac' => '112233445566', 'unixtime' => 1_770_264_642 },
            'switch:0' => { 'apower' => 75.2, 'temperature' => { 'tC' => 35.1 } },
          },
        },
      ]
    end

    describe '#solectrus_records' do
      subject(:records) { adapter.solectrus_records }

      before do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: batch_response.to_json, headers: { 'Content-Type' => 'application/json' })
      end

      it 'returns an array of SolectrusRecord' do
        expect(records).to all(be_a(SolectrusRecord))
      end

      it 'returns one record per device' do
        expect(records.size).to eq(2)
      end

      it 'assigns correct measurements' do
        expect(records.map(&:measurement)).to eq(%w[meter_a meter_b])
      end

      it 'parses power values from first device' do
        expect(records[0].power).to eq(450.8)
        expect(records[0].power_a).to eq(100.5)
        expect(records[0].power_b).to eq(200.3)
        expect(records[0].power_c).to eq(150.0)
      end

      it 'parses power values from second device' do
        expect(records[1].power_a).to eq(75.2)
      end

      it 'parses temperature' do
        expect(records[0].temp).to eq(42.5)
        expect(records[1].temp).to eq(35.1)
      end

      it 'uses sys.unixtime as device_time' do
        records.each do |record|
          expect(record.device_time).to eq(1_770_264_642)
        end
      end

      it 'logs batch results' do
        records
        adapter.log_batch_results(1)
        expect(logger.info_messages).to include(/Got 2 records:/)
      end

      it 'annotates skipped records' do
        records
        adapter.log_batch_results(1, skipped_measurements: ['meter_a'])
        expect(logger.info_messages).to include(/\[skipped\]/)
        expect(logger.success_messages.size).to eq(1)
      end
    end

    describe '#solectrus_record' do
      before do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: batch_response.to_json, headers: { 'Content-Type' => 'application/json' })
      end

      it 'returns the first record' do
        record = adapter.solectrus_record
        expect(record).to be_a(SolectrusRecord)
        expect(record.measurement).to eq('meter_a')
      end
    end

    describe 'offline device handling' do
      before do
        offline_response = batch_response.map(&:dup)
        offline_response[0] = offline_response[0].merge('online' => 0)

        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: offline_response.to_json, headers: { 'Content-Type' => 'application/json' })
      end

      it 'skips offline devices' do
        records = adapter.solectrus_records
        expect(records.size).to eq(1)
        expect(records[0].measurement).to eq('meter_b')
        expect(logger.warn_messages).to include(/device_aaa is offline/)
      end

      it 'is reachable when all devices are offline' do
        all_offline = batch_response.map { |device| device.merge('online' => 0) }
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: all_offline.to_json, headers: { 'Content-Type' => 'application/json' })

        expect(adapter.solectrus_records).to eq([])
        expect(adapter.unreachable_reason).to be_nil
      end
    end

    describe 'missing device handling' do
      before do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: [batch_response[1]].to_json, headers: { 'Content-Type' => 'application/json' })
      end

      it 'skips devices missing in the response' do
        records = adapter.solectrus_records
        expect(records.map(&:measurement)).to eq(['meter_b'])
        expect(logger.warn_messages).to include('Device device_aaa not found in batch response')
      end
    end

    describe 'temperature sensor' do
      before do
        batch_response[0]['status'] = { 'temperature:0' => { 'tC' => 12.1 } }

        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: batch_response.to_json, headers: { 'Content-Type' => 'application/json' })
      end

      it 'returns and logs the temperature without power' do
        expect(adapter.solectrus_records.first).to have_attributes(temp: 12.1, power: nil)

        adapter.log_batch_results(1)
        expect(logger.success_messages.first).to match(/device_aaa: [\d:]+, Temperature 12.1 °C\z/)
      end
    end

    describe 'device without power and temperature' do
      before do
        batch_response[0]['status'] = { 'sys' => { 'mac' => 'AABBCCDDEEFF' } }

        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: batch_response.to_json, headers: { 'Content-Type' => 'application/json' })
      end

      it 'skips only this device' do
        expect(adapter.solectrus_records.map(&:measurement)).to eq(['meter_b'])
        expect(logger.warn_messages).to include(/device_aaa: No power or temperature found/)
      end
    end

    describe 'stale device handling' do
      before do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 200, body: batch_response.to_json, headers: { 'Content-Type' => 'application/json' })

        # Move "now" far past the cached status (1_770_264_642) so it is stale.
        allow(Time).to receive(:now).and_return(Time.at(1_770_264_642 + 3600))
      end

      it 'skips online devices whose cached data is too old' do
        records = adapter.solectrus_records
        expect(records).to be_empty
        expect(logger.warn_messages).to include(/data is stale/)
      end

      context 'when the cloud updated a Gen1 device recently' do
        let(:batch_response) do
          updated = Time.at(1_770_264_642 + 3600 - 10).utc.strftime('%F %T')

          super().tap do |devices|
            devices[1]['status'] = {
              '_updated' => updated,
              'unixtime' => 1_770_264_642,
              'meters' => [{ 'power' => 10.61 }],
            }
          end
        end

        it 'keeps the device although its unixtime is old' do
          expect(adapter.solectrus_records.map(&:power)).to eq([10.61])
        end
      end
    end

    describe 'error handling' do
      it 'returns empty array on error and is unreachable' do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_raise(StandardError.new('connection failed'))

        records = adapter.solectrus_records
        expect(records).to eq([])
        expect(logger.error_messages).to include(/Error getting data from Shelly Cloud/)
        expect(adapter.unreachable_reason).to eq('connection failed')
      end

      it 'retries after a rate limit' do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(
            { status: 429 },
            { status: 200, body: batch_response.to_json, headers: { 'Content-Type' => 'application/json' } },
          )
        allow(adapter).to receive(:sleep) # rubocop:disable RSpec/SubjectStub

        expect(adapter.solectrus_records.size).to eq(2)
        expect(adapter).to have_received(:sleep).with(be_between(10, 30)).once # rubocop:disable RSpec/SubjectStub
        expect(logger.warn_messages).to include(/Rate limit hit \(429\)/)
      end

      it 'is unreachable on a server error' do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 503)

        expect(adapter.solectrus_records).to eq([])
        expect(adapter.unreachable_reason).to eq('HTTP 503')
      end

      it 'is reachable with a wrong auth key, because a restart cannot fix it' do
        stub_request(:post, 'https://shelly-42-eu.shelly.cloud/v2/devices/api/get?auth_key=abcsecret')
          .to_return(status: 401)

        expect(adapter.solectrus_records).to eq([])
        expect(logger.error_messages).to include(/auth key missing or wrong/)
        expect(adapter.unreachable_reason).to be_nil
      end
    end
  end
end

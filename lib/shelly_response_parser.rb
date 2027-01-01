require 'solectrus_record'
require 'time'

class ShellyResponseParser
  # Logged by the adapters when there is no record because of missing values
  NO_DATA_MESSAGE = 'No power or temperature found (unsupported device or profile?)'.freeze

  CHANNELS = %w[a b c d].freeze

  def initialize(json, invert_power: false)
    data = JSON.parse(json)

    # The V1 cloud API wraps the device status, all other sources return it as is
    @status = data.dig('data', 'device_status') || data
    @invert_power = invert_power
  end
  attr_reader :status, :invert_power

  # A device without a power value (e.g. a temperature sensor) gets a record
  # without power, because 0 W would be fabricated data. Returns nil if there
  # is no temperature either.
  def solectrus_record(id: 1, response_duration: nil, measurement: nil)
    return unless power || temp

    SolectrusRecord.new(
      id:,
      mac:,
      time: Time.now.to_i,
      device_time:,
      payload: record_hash.merge(response_duration:),
      measurement:,
    )
  end

  private

  def record_hash
    { temp:, power:, **channel_powers }.compact
  end

  def mac
    status.dig('sys', 'mac') || status['mac']
  end

  # When the device (or cloud cache) last reported. Only used for staleness
  # detection - the record's point time is the collection time. May be nil
  # when the response carries no usable timestamp. Gen1 devices without NTP
  # sync report unixtime 0 - treat that as missing, not as 1970.
  #
  # The cloud-side status timestamp (`ts`) reflects when the device last
  # reported to the cloud. It is fresher than the device's `sys.unixtime`,
  # which lives in a separate sub-object and only refreshes on a full status
  # update - on partial updates it can lag many minutes behind.
  def device_time
    [
      status['ts'],
      cloud_updated_at,
      status['unixtime'],
      status.dig('sys', 'unixtime'),
    ].compact.map(&:to_i).find(&:positive?)
  end

  # Gen1 devices have no `ts`. Their `unixtime` only changes on a full status
  # update and can lag for hours, while the cloud keeps `_updated` current on
  # every report. It is a UTC time without a zone, e.g. "2026-12-31 16:49:03".
  def cloud_updated_at
    updated = status['_updated']
    Time.parse("#{updated} UTC") if updated
  rescue ArgumentError
    nil
  end

  def temp
    (
      status.dig('temperature:0', 'tC') ||
      status.dig('switch:0', 'temperature', 'tC') ||
      status.dig('tmp', 'tC') # Gen1
    )&.to_f
  end

  def power
    device_total || channels_total
  end

  def device_total
    signed(
      status['total_power'] ||
      status.dig('pm1:0', 'apower') ||
      status.dig('em:0', 'total_act_power'),
    )
  end

  # nil (not 0) if no channel has a power value
  def channels_total
    channel_powers.values.sum if channel_powers.any?
  end

  def channel_powers
    @channel_powers ||=
      CHANNELS.each_with_index.to_h { |letter, index| [:"power_#{letter}", channel_power(letter, index)] }.compact
  end

  def channel_power(letter, index)
    signed(
      status.dig('emeters', index, 'power') ||
      status.dig('meters', index, 'power') ||
      status.dig('em:0', "#{letter}_act_power") ||
      status.dig("em1:#{index}", 'act_power') ||
      status.dig("switch:#{index}", 'apower'),
    )
  end

  def signed(value)
    return unless value

    invert_power ? -value.to_f : value.to_f
  end
end

require 'solectrus_record'
require 'time'

class ShellyResponseParser
  def initialize(json, invert_power: false)
    data = JSON.parse(json)

    # The V1 cloud API wraps the device status, all other sources return it as is
    @status = data.dig('data', 'device_status') || data
    @invert_power = invert_power
  end
  attr_reader :status, :invert_power

  def solectrus_record(id: 1, response_duration: nil, measurement: nil)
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
    {
      temp:,
      power:,
      power_a:,
      power_b:,
      power_c:,
      power_d:,
    }.compact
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
      status.dig('switch:0', 'temperature', 'tC')
    )&.to_f
  end

  def power
    raw = raw_power_value&.to_f
    raw && invert_power ? -raw : raw
  end

  def raw_power_value
    status['total_power'] ||
      status.dig('pm1:0', 'apower') ||
      status.dig('em:0', 'total_act_power') ||
      channels_total
  end

  def channels_total
    power_a.to_f + power_b.to_f + power_c.to_f + power_d.to_f
  end

  def power_a
    (
      status.dig('emeters', 0, 'power') ||
      status.dig('meters', 0, 'power') ||
      status.dig('em:0', 'a_act_power') ||
      status.dig('em1:0', 'act_power') ||
      status.dig('switch:0', 'apower')
    )&.to_f
  end

  def power_b
    (
      status.dig('emeters', 1, 'power') ||
      status.dig('meters', 1, 'power') ||
      status.dig('em:0', 'b_act_power') ||
      status.dig('em1:1', 'act_power') ||
      status.dig('switch:1', 'apower')
    )&.to_f
  end

  def power_c
    (
      status.dig('emeters', 2, 'power') ||
      status.dig('meters', 2, 'power') ||
      status.dig('em:0', 'c_act_power') ||
      status.dig('switch:2', 'apower')
    )&.to_f
  end

  def power_d
    status.dig('switch:3', 'apower')&.to_f
  end
end

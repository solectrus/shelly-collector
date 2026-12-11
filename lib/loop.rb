require 'buffer_store'
require 'influx_push'
require 'shelly_pull'
require 'forwardable'

class Loop
  extend Forwardable

  def_delegators :config, :logger

  # Raised when no Shelly device was reachable for max_unreachable seconds
  class ShellyUnreachable < StandardError; end

  def self.start(config:, max_count: nil, max_wait: 6, max_unreachable: 600, &)
    new(config:, max_count:, max_wait:, max_unreachable:, &).start
  end

  def initialize(config:, max_count:, max_wait:, max_unreachable:)
    @config = config
    @max_count = max_count
    @max_wait = max_wait
    @max_unreachable = max_unreachable
  end

  attr_reader :config, :max_count, :max_wait, :max_unreachable
  attr_accessor :queue

  def start
    self.queue = Queue.new

    # Restore records buffered before the last shutdown
    restore_buffer

    # Start pulling even if InfluxDB is not ready (e.g. internet outage).
    # Records are buffered in the queue and pushed as soon as InfluxDB is available.
    wait_for_influx(max_wait)

    pull_thread =
      Thread.new do
        # start joins this thread and handles what it raises, so the default
        # report on stderr would only repeat the log. The flag has to be set
        # from inside, because the thread can raise before a caller reaches it.
        Thread.current.report_on_exception = false

        pull_loop
      end
    push_thread = Thread.new { push_loop }

    # Wait for the pull thread to finish (will happen if max_count is set)
    pull_thread.join

    # Push any remaining records to InfluxDB
    close_queue

    # Wait for the push thread to finish (will happen because queue is closed)
    push_thread.join
  rescue SystemExit, SignalException # SignalException covers SIGTERM (docker stop) and SIGINT
    shutdown(pull_thread, push_thread)
  rescue ShellyUnreachable
    # Keep the records for the next start, then tell the caller to exit
    shutdown(pull_thread, push_thread)
    raise
  end

  private

  def shelly_pull
    @shelly_pull ||= ShellyPull.new(config:, queue:)
  end

  # Pull data from Shelly and add to queue
  def pull_loop
    loop do
      shelly_pull.next
      check_reachable

      break if max_count && shelly_pull.count >= max_count

      sleep config.shelly_interval
    end
  end

  # The time counts from the first failure after the last success, so an
  # outage ends the collector only once it lasts max_unreachable seconds
  def check_reachable
    reason = shelly_pull.unreachable_reason
    unless reason
      @unreachable_since = nil
      return
    end

    now = monotonic_time
    @unreachable_since ||= now
    return if now - @unreachable_since < max_unreachable

    logger.error "No Shelly device reachable for #{max_unreachable} seconds (#{reason}) - " \
                 'exiting, so Docker can restart the container'
    raise ShellyUnreachable
  end

  # Not affected by a change of the system clock, unlike Time.now
  def monotonic_time
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def wait_for_influx(max_wait)
    logger.info 'Wait until InfluxDB is ready ...', newline: false

    count = 0
    until (ready = influx_push.ready?) || (max_wait && count >= max_wait)
      logger.info '.', newline: false
      count += 1
      sleep 5
    end

    if ready
      logger.info ' OK'
    else
      logger.error "\nInfluxDB not ready after #{count * 5} seconds, records will be buffered until it is available"
      influx_push.mark_unavailable
    end
    logger.info ''
  end

  # Push data from queue to InfluxDB
  def push_loop
    influx_push.run
  end

  def influx_push
    @influx_push ||= InfluxPush.new(config:, queue:)
  end

  def buffer_store
    @buffer_store ||= BufferStore.new(logger:)
  end

  # Threads are nil if the signal arrives while waiting for InfluxDB
  def shutdown(pull_thread, push_thread)
    logger.error 'Exiting...'

    # Stop pulling data from Shelly
    pull_thread&.exit

    # Stop pushing data to InfluxDB
    push_thread&.exit
    push_thread&.join

    # Save the records that could not be pushed
    save_buffer
  end

  def restore_buffer
    buffer_store.load.each { |record| queue << record }
  end

  def save_buffer
    records = influx_push.pending_records
    records << queue.pop until queue.empty?

    # Records can be in both places if the thread was killed while waiting to retry
    buffer_store.save(records.uniq)
  end

  def close_queue
    until queue.empty?
      logger.info "Waiting for #{queue.size} records to be pushed to InfluxDB"
      sleep 1
    end

    queue.close
  end
end

# Workaround for a deadlock in Active Record's Ractor support.
#
# Rails runs every DB operation of every Ractor on one main-Ractor thread. When one of them waits
# (for the SQLite write lock, or for a free connection), the COMMIT or checkin that would end the
# wait is stuck behind it.
#
# Here each DB connection gets its own main-Ractor thread (a "lane"), and a Ractor waits for a free
# lane on its own side. Remove this file once Rails no longer needs it.
module RactorDbDispatch
  # Hands out lanes. Runs on the main Ractor.
  class Lanes
    def initialize
      @port = Ractor::Port.new
      inbox = Queue.new
      Thread.new { loop { inbox << @port.receive } }
      Thread.new { serve(inbox) }
      Ractor.make_shareable(self)
    end

    # Waits in the calling Ractor, so that no main-Ractor thread is blocked.
    def acquire(pool)
      reply = Ractor::Port.new
      config = pool.db_config
      @port << [ :acquire, pool.key, config.max_connections, config.checkout_timeout, reply ].freeze
      lane = reply.receive
      lane or raise ActiveRecord::ConnectionTimeoutError,
                    "could not obtain a connection from the pool within #{config.checkout_timeout} seconds"
    end

    def release(pool, lane)
      @port << [ :release, pool.key, lane ].freeze
    end

    private

    def serve(inbox)
      pools = Hash.new { |h, k| h[k] = { free: [], size: 0, waiting: [] } }
      loop do
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        deadline = pools.each_value.filter_map { |pool| pool[:waiting].first&.last }.min
        op, key, *args = inbox.pop(timeout: deadline && [ deadline - now, 0 ].max)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if op == :acquire
          max, timeout, reply = args
          pools[key][:max] = max
          pools[key][:waiting] << [ reply, now + timeout ]
        elsif op == :release
          pools[key][:free] << args.first
        end
        pools.each_value { |pool| hand_out(pool, now) }
      end
    end

    def hand_out(pool, now)
      until pool[:waiting].empty?
        reply, deadline = pool[:waiting].first
        if pool[:free].empty? && pool[:size] < pool[:max]
          pool[:free] << Ractor::Dispatch::Executor.new
          pool[:size] += 1
        end
        lane = pool[:free].first
        break if lane.nil? && now < deadline

        pool[:waiting].shift
        begin
          reply << lane
          pool[:free].shift
        rescue Ractor::ClosedError
          # The caller is gone. Keep the lane for the next one.
        end
      end
    end
  end

  # Proxy#main_operation, on a lane instead of the shared thread.
  def self.run(lane, connection_pool, &block)
    proxy = ActiveRecord::ConnectionAdapters::RactorConnectionHandler::Proxy
    operation = ActiveSupport::Ractors.shareable_proc(self: proxy, &block)
    deadline = ActiveSupport::Ractors.make_shareable(ActiveSupport.deadline, copy: true)
    outcome = lane.run do
      ActiveRecord::ConnectionAdapters::RactorConnectionHandler::Proxy.capture_transport_errors do
        ActiveSupport.with_deadline(deadline, &operation)
      end
    end
    raise outcome.exception(connection_pool: connection_pool) if outcome.is_a?(proxy::ErrorResponse)

    outcome
  end

  module Pool
    def checkout(...)
      return super if state.pinned_connection

      lane = LANES.acquire(self)
      begin
        ActiveSupport::IsolatedExecutionState[:ractor_db_lane] = lane
        super.tap { |connection| connection.db_lane = lane }
      rescue Exception
        LANES.release(self, lane)
        raise
      ensure
        ActiveSupport::IsolatedExecutionState[:ractor_db_lane] = nil
      end
    end

    private

    def main_operation(connection_pool: nil, &block)
      lane = ActiveSupport::IsolatedExecutionState[:ractor_db_lane]
      lane ? RactorDbDispatch.run(lane, connection_pool, &block) : super
    end
  end

  module Connection
    attr_writer :db_lane

    %i[release_connection remove_connection discard!].each do |name|
      class_eval <<~RUBY, __FILE__, __LINE__ + 1
        def #{name}
          super
        ensure
          lane, @db_lane = @db_lane, nil
          LANES.release(@pool, lane) if lane
        end
      RUBY
    end

    private

    def main_operation(connection_pool: nil, &block)
      @db_lane ? RactorDbDispatch.run(@db_lane, connection_pool, &block) : super
    end
  end
end

ActiveSupport.on_load(:before_ractorize) do
  require "ractor/dispatch"
  RactorDbDispatch.const_set(:LANES, RactorDbDispatch::Lanes.new)
  handler = ActiveRecord::ConnectionAdapters::RactorConnectionHandler
  handler::ProxyConnectionPool.prepend(RactorDbDispatch::Pool)
  handler::AbstractProxyAdapter.prepend(RactorDbDispatch::Connection)
end

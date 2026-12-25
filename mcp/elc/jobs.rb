module Elc
  # Maps take minutes (about 4 for Spain at 1 km), longer than a client or
  # Cloudflare (100 s) waits for an answer. So each map is made in the
  # background, one at a time (memory: vps80 is short of RAM), and a call
  # waits for it at most WAIT seconds. A call that finds its map still being
  # made says so; calling again with the same arguments gets the map once it
  # is done. A finished map is handed to the next call that asks and then
  # forgotten here: the tool's snapshot cache answers repeats after that.
  module Jobs
    WAIT = 50 # seconds

    @jobs = {}
    @mutex = Mutex.new

    module_function

    # @param key [String] what the job makes (the tool's arguments)
    # @yield makes it, in a background thread; its value is the answer
    # @return [Array] [:done, answer], [:running, started] or [:busy, started of the job running]
    # @raise whatever the job raised (once; a later call starts afresh)
    def run(key, wait: WAIT, &block)
      job, busy = @mutex.synchronize { @jobs[key] ? [@jobs[key], nil] : start_or_busy(key, block) }
      return [:busy, busy[:started]] if busy

      job[:thread].join(wait)
      @mutex.synchronize { outcome(key, job) }
    end

    def start_or_busy(key, block)
      running = @jobs.values.find { |job| job[:state] == :running }
      return [nil, running] if running

      job = { state: :running, started: Time.now }
      job[:thread] = Thread.new do
        job[:answer] = block.call
        job[:state] = :done
      rescue StandardError => e
        job[:error] = e
        job[:state] = :failed
      end
      @jobs[key] = job
      [job, nil]
    end

    def outcome(key, job)
      case job[:state]
      when :done then [:done, @jobs.delete(key)[:answer]]
      when :failed
        @jobs.delete(key)
        raise job[:error]
      else [:running, job[:started]]
      end
    end

    # For tests.
    def clear
      @mutex.synchronize { @jobs.clear }
    end
  end
end

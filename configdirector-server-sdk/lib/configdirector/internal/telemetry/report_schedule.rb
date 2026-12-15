# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      class ReportSchedule
        def initialize(timing)
          @timing = timing
          @lock = Mutex.new
          @thread = nil
        end

        def start(&take_a_turn)
          @lock.synchronize do
            return if @thread&.alive?

            @thread = StoppableThread.start("configdirector-telemetry") { take_a_turn_after_each_pause(take_a_turn) }
          end
        end

        def stop
          @lock.synchronize { @thread }&.stop
        end

        def wait_for_a_report_being_sent
          @lock.synchronize { @thread }&.join_within(@timing.seconds_a_report_may_take)
        end

        private

        def take_a_turn_after_each_pause(take_a_turn)
          seconds_before_the_next_turn = @timing.seconds_before_the_first_report

          loop do
            StoppableThread.stoppable { @timing.pause_before_the_next_turn.call(seconds_before_the_next_turn) }
            seconds_before_the_next_turn = take_a_turn.call
          end
        end
      end
    end
  end
end

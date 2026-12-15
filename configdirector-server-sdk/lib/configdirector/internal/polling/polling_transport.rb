# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Polling
      class PollingTransport
        SECONDS_CLOSE_WAITS_FOR_THE_THREAD = 5

        private_constant :SECONDS_CLOSE_WAITS_FOR_THE_THREAD

        def initialize(endpoint:, timing:, logger:, rejections_in_a_row:)
          @session = PollingSession.new(
            endpoint: endpoint, timing: timing, log: Logging::ClientLog.new(logger, component: "PollingTransport"),
            rejections_in_a_row: rejections_in_a_row
          )
          @lock = Mutex.new
          @closed = false
          @polling_thread = nil
        end

        def open(report_rejection:, &deliver_payload_text)
          what_follows_the_poll = @session.poll(
            application_asked_for_the_poll: true, report_rejection: report_rejection, &deliver_payload_text
          )
          poll_on_every_interval_unless_closed(report_rejection: report_rejection, &deliver_payload_text)
          what_follows_the_poll
        end

        def continue_the_session_without_its_polling_thread
          polling_thread = @lock.synchronize { @polling_thread }
          stop_and_join(polling_thread) unless polling_thread&.current?
          @session = @session.session_continued_by_a_later_init
        end

        def restart_in_a_forked_process(report_rejection:, &deliver_payload_text)
          @session = @session.session_of_a_forked_process
          start_the_polling_thread_unless_closed do
            @session.poll(
              application_asked_for_the_poll: false, report_rejection: report_rejection, &deliver_payload_text
            )
            @session.poll_on_every_interval(report_rejection: report_rejection, &deliver_payload_text)
          end
        end

        def close
          polling_thread = @lock.synchronize do
            @closed = true
            @polling_thread
          end
          stop_and_join(polling_thread)
        end

        private

        def stop_and_join(polling_thread)
          return if polling_thread.nil?

          polling_thread.stop
          polling_thread.join_within(SECONDS_CLOSE_WAITS_FOR_THE_THREAD)
        end

        def poll_on_every_interval_unless_closed(report_rejection:, &deliver_payload_text)
          start_the_polling_thread_unless_closed do
            @session.poll_on_every_interval(report_rejection: report_rejection, &deliver_payload_text)
          end
        end

        def start_the_polling_thread_unless_closed(&polling)
          @lock.synchronize do
            return if @closed

            @polling_thread&.stop
            @polling_thread = StoppableThread.start("configdirector-polling", &polling)
          end
        end
      end
    end
  end
end

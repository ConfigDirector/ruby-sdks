# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Streaming
      class ReconnectingStream
        ATTEMPTS_LOGGED_AT_INFO = 5

        private_constant :ATTEMPTS_LOGGED_AT_INFO

        def initialize(endpoint:, timing:, heartbeats:, log:, rejections_in_a_row:)
          @endpoint = endpoint
          @timing = timing
          @heartbeats = heartbeats
          @log = log
          @rejections_in_a_row = rejections_in_a_row
          @failed_attempts_in_a_row = 0
          @last_event_id = ""
        end

        def keep_open(application_asked_for_the_first_request:, report_rejection:, &deliver_event_data)
          application_asked_for_the_request = application_asked_for_the_first_request
          loop do
            stream_end = stream_until_it_ends(&deliver_event_data)
            case stream_end.what_follows
            when :no_reconnection then return
            when :reconnection
              pause_after_the_failed_attempt(stream_end, application_asked_for_the_request, report_rejection)
            end
            application_asked_for_the_request = false
          end
        end

        private

        def stream_until_it_ends(&deliver_event_data)
          connection = StreamConnection.new(
            endpoint: @endpoint, timing: @timing, last_event_id: @last_event_id
          ) { |event_data| deliver(event_data, &deliver_event_data) }
          stream_end = connection.stream_until_it_ends { take_note_of_the_open_stream_of(connection) }
          @last_event_id = stream_end.last_event_id
          @log.debug { "Disconnected: #{stream_end.cause}" }
          stream_end
        ensure
          @heartbeats.stream_ended
        end

        def take_note_of_the_open_stream_of(connection)
          @failed_attempts_in_a_row = 0
          @rejections_in_a_row.start_over
          @heartbeats.stream_opened(connection.session_id)
          @log.debug { "Connected" }
        end

        def deliver(event_data)
          begin
            yield event_data
          rescue StandardError => e
            @log.error("Error parsing and dispatching config data update: #{e.class}: #{e.message.inspect}")
          end
          StoppableThread.stop_here_if_asked_to
        end

        def pause_after_the_failed_attempt(stream_end, application_asked_for_the_request, report_rejection)
          @failed_attempts_in_a_row += 1
          retry_of_the_request = retry_of_the_failed_attempt(stream_end, application_asked_for_the_request)
          case retry_of_the_request.kind
          when :rejection_reported_in_full then report_the_rejection(stream_end, retry_of_the_request, report_rejection)
          when :rejection_logged_as_a_warning then warn_of_the_rejection(stream_end, retry_of_the_request)
          when :another_failure then log_the_reconnect_attempt(retry_of_the_request)
          end
          StoppableThread.stoppable { @timing.pause_before_reconnecting.call(retry_of_the_request.wait_seconds) }
        end

        def retry_of_the_failed_attempt(stream_end, application_asked_for_the_request)
          @rejections_in_a_row.retry_of_a_failed_request(
            request_rejected: stream_end.rejected?, failed_attempts_in_a_row: @failed_attempts_in_a_row,
            application_asked_for_the_request: application_asked_for_the_request,
            random_fraction: @timing.random_fraction.call,
            seconds_the_server_asked_to_wait: stream_end.seconds_the_server_asked_to_wait
          )
        end

        def report_the_rejection(stream_end, retry_of_the_request, report_rejection)
          rejection = retry_of_the_request.error_of_the_rejection(
            "Connection failed with status: #{stream_end.status}", status: stream_end.status
          )
          @log.error(rejection.message)
          report_rejection.call(rejection)
        end

        def warn_of_the_rejection(stream_end, retry_of_the_request)
          @log.warn(
            retry_of_the_request.warning_of_the_rejection("Connection failed with status: #{stream_end.status}")
          )
        end

        def log_the_reconnect_attempt(retry_of_the_request)
          line = "Scheduling reconnect attempt ##{@failed_attempts_in_a_row} in " \
                 "#{format("%g", retry_of_the_request.wait_seconds)} seconds."
          @failed_attempts_in_a_row > ATTEMPTS_LOGGED_AT_INFO ? @log.warn(line) : @log.info(line)
        end
      end
    end
  end
end

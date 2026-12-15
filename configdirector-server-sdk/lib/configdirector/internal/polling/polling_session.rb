# frozen_string_literal: true

require "securerandom"

module ConfigDirector
  module Internal
    module Polling
      class PollingSession
        def initialize(
          endpoint:, timing:, log:, rejections_in_a_row:, session_id: SecureRandom.uuid, last_update_timestamp: nil
        )
          @endpoint = endpoint
          @timing = timing
          @log = log
          @rejections_in_a_row = rejections_in_a_row
          @session_id = session_id
          @last_update_timestamp = last_update_timestamp
          @seconds_before_the_next_poll = timing.seconds_between_polls
        end

        def poll(application_asked_for_the_poll:, report_rejection:, &deliver_payload_text)
          answer = answer_retried_once_when_unanswered
          what_follows = answer.what_follows

          case what_follows
          when :delivery
            return deliver(answer, application_asked_for_the_poll, report_rejection, &deliver_payload_text)
          when :no_delivery then take_note_of_the_accepted_poll
          when :retry then retry_after_the_failure_of(answer, application_asked_for_the_poll, report_rejection)
          end

          what_follows
        end

        def session_of_a_forked_process
          session_with_the_id(SecureRandom.uuid)
        end

        def session_continued_by_a_later_init
          session_with_the_id(@session_id)
        end

        def poll_on_every_interval(report_rejection:, &deliver_payload_text)
          loop do
            StoppableThread.stoppable { @timing.pause_before_the_next_poll.call(@seconds_before_the_next_poll) }
            poll(application_asked_for_the_poll: false, report_rejection: report_rejection, &deliver_payload_text)
          end
        end

        private

        def session_with_the_id(session_id)
          PollingSession.new(
            endpoint: @endpoint, timing: @timing, log: @log, rejections_in_a_row: @rejections_in_a_row,
            session_id: session_id, last_update_timestamp: @last_update_timestamp
          )
        end

        def answer_retried_once_when_unanswered
          deadline = Connection::RequestDeadline.new(
            seconds_the_request_may_take: @timing.seconds_a_poll_may_take,
            monotonic_seconds: @timing.monotonic_seconds
          )
          answer = answer_before(deadline)
          return answer unless answer.sent_again_at_once?

          @log.debug { "The poll got no answer and is sent again at once" }
          answer_before(deadline)
        end

        def answer_before(deadline)
          request = PollRequest.new(
            endpoint: @endpoint, session_id: @session_id, last_update_timestamp: @last_update_timestamp,
            deadline: deadline
          )

          StoppableThread.stoppable { request.answer }
        end

        def deliver(answer, application_asked_for_the_poll, report_rejection)
          yield answer.payload_text.to_s
          @last_update_timestamp = answer.timestamp || @last_update_timestamp
          take_note_of_the_accepted_poll
          :delivery
        rescue StandardError => e
          retry_after_the_failure_of(
            PollAnswer.unreadable("#{e.class}: #{e.message.inspect}"), application_asked_for_the_poll, report_rejection
          )
          :retry
        end

        def take_note_of_the_accepted_poll
          @rejections_in_a_row.start_over
          @seconds_before_the_next_poll = @timing.seconds_between_polls
        end

        def retry_after_the_failure_of(answer, application_asked_for_the_poll, report_rejection)
          retry_of_the_poll = retry_of_the_failed_poll(answer, application_asked_for_the_poll)
          @seconds_before_the_next_poll = retry_of_the_poll.wait_seconds

          case retry_of_the_poll.kind
          when :rejection_reported_in_full then report_the_rejection(answer, retry_of_the_poll, report_rejection)
          when :rejection_logged_as_a_warning
            @log.warn(retry_of_the_poll.warning_of_the_rejection(answer.failure_message.to_s))
          when :another_failure then @log.error("Error during polling: #{answer.failure_message}")
          end
        end

        def retry_of_the_failed_poll(answer, application_asked_for_the_poll)
          @rejections_in_a_row.retry_of_a_failed_poll(
            poll_rejected: answer.rejected?, application_asked_for_the_poll: application_asked_for_the_poll,
            random_fraction: @timing.random_fraction.call, polling_interval_seconds: @timing.seconds_between_polls,
            seconds_the_server_asked_to_wait: answer.seconds_named_by_retry_after
          )
        end

        def report_the_rejection(answer, retry_of_the_poll, report_rejection)
          rejection = retry_of_the_poll.error_of_the_rejection(answer.failure_message.to_s, status: answer.status)
          @log.error(rejection.message)
          report_rejection.call(rejection)
        end
      end
    end
  end
end

# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Connection
      RetryOfAFailedRequest = Data.define(:kind, :rejections_in_a_row, :wait_seconds)

      class RetryOfAFailedRequest
        MILLISECONDS_PER_SECOND = 1000
        MILLISECONDS_PER_MINUTE = 60_000
        DOUBLING_REJECTION_STEPS_MINUTES = [1, 2, 4, 8, 16, 32].freeze
        LONGEST_REJECTION_STEP_MINUTES = 60
        LARGEST_RECONNECT_STEP_EXPONENT = 9
        SHORTEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS = 1
        LONGEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS = 3600

        private_constant :MILLISECONDS_PER_SECOND, :MILLISECONDS_PER_MINUTE, :DOUBLING_REJECTION_STEPS_MINUTES,
                         :LONGEST_REJECTION_STEP_MINUTES, :LARGEST_RECONNECT_STEP_EXPONENT,
                         :SHORTEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS, :LONGEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS

        def self.after_a_failed_request(
          request_rejected:, rejections_in_a_row_before:, failed_attempts_in_a_row:,
          application_asked_for_the_request:, random_fraction:, seconds_the_server_asked_to_wait:
        )
          if request_rejected
            return after_a_rejection(rejections_in_a_row_before, application_asked_for_the_request, random_fraction)
          end

          new(
            kind: :another_failure, rejections_in_a_row: rejections_in_a_row_before,
            wait_seconds: seconds_before_reconnecting(
              failed_attempts_in_a_row, seconds_the_server_asked_to_wait, random_fraction
            )
          )
        end

        def self.after_a_failed_poll(
          poll_rejected:, rejections_in_a_row_before:, application_asked_for_the_poll:, random_fraction:,
          polling_interval_seconds:, seconds_the_server_asked_to_wait:
        )
          unless poll_rejected
            return new(
              kind: :another_failure, rejections_in_a_row: rejections_in_a_row_before,
              wait_seconds: seconds_before_polling_again(polling_interval_seconds, seconds_the_server_asked_to_wait)
            )
          end

          retry_of_the_poll = after_a_rejection(
            rejections_in_a_row_before, application_asked_for_the_poll, random_fraction
          )
          retry_of_the_poll.with(wait_seconds: [polling_interval_seconds, retry_of_the_poll.wait_seconds].max)
        end

        def self.wait_seconds_after_rejections_in_a_row(rejections_in_a_row, random_fraction)
          step_minutes = DOUBLING_REJECTION_STEPS_MINUTES.fetch(
            rejections_in_a_row - 1, LONGEST_REJECTION_STEP_MINUTES
          )

          wait_seconds_spread_over_a_step_of(step_minutes * MILLISECONDS_PER_MINUTE, random_fraction)
        end

        def self.after_a_rejection(rejections_in_a_row_before, application_asked_for_the_request, random_fraction)
          rejections_in_a_row = rejections_in_a_row_before + 1
          rejection_reported_in_full = rejections_in_a_row_before.zero? || application_asked_for_the_request

          new(
            kind: rejection_reported_in_full ? :rejection_reported_in_full : :rejection_logged_as_a_warning,
            rejections_in_a_row: rejections_in_a_row,
            wait_seconds: wait_seconds_after_rejections_in_a_row(rejections_in_a_row, random_fraction)
          )
        end

        def self.seconds_before_reconnecting(
          failed_attempts_in_a_row, seconds_the_server_asked_to_wait, random_fraction
        )
          unless seconds_the_server_asked_to_wait.nil?
            return seconds_the_server_asked_to_wait.clamp(
              SHORTEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS, LONGEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS
            )
          end

          step_seconds = 1 << [failed_attempts_in_a_row, LARGEST_RECONNECT_STEP_EXPONENT].min
          wait_seconds_spread_over_a_step_of(step_seconds * MILLISECONDS_PER_SECOND, random_fraction)
        end

        def self.seconds_before_polling_again(polling_interval_seconds, seconds_the_server_asked_to_wait)
          seconds_the_server_asked_for = [
            seconds_the_server_asked_to_wait || 0, LONGEST_WAIT_THE_SERVER_CAN_ASK_FOR_SECONDS
          ].min

          [polling_interval_seconds, seconds_the_server_asked_for].max
        end

        def self.wait_seconds_spread_over_a_step_of(step_milliseconds, random_fraction)
          fixed_half_milliseconds = step_milliseconds / 2.0
          (fixed_half_milliseconds + (random_fraction * fixed_half_milliseconds)).floor.fdiv(MILLISECONDS_PER_SECOND)
        end

        private_class_method :after_a_rejection, :seconds_before_reconnecting, :seconds_before_polling_again,
                             :wait_seconds_spread_over_a_step_of

        def error_of_the_rejection(rejection_in_words, status:)
          ConfigDirectorConnectionError.new("#{rejection_in_words}. #{next_attempt_in_words}", status: status)
        end

        def warning_of_the_rejection(rejection_in_words)
          "#{rejection_in_words} again. #{next_attempt_in_words}"
        end

        private

        def next_attempt_in_words
          "The client will try again in #{WaitInWords.of(wait_seconds)}."
        end
      end
    end
  end
end

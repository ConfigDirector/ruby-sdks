# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Connection
      class RejectionsInARow
        def initialize
          @lock = Mutex.new
          @count = 0
        end

        def any?
          @lock.synchronize { @count.positive? }
        end

        def start_over
          @lock.synchronize { @count = 0 }
        end

        def retry_of_a_failed_request(
          request_rejected:, failed_attempts_in_a_row:, application_asked_for_the_request:, random_fraction:,
          seconds_the_server_asked_to_wait:
        )
          @lock.synchronize do
            keep_the_count_of(
              RetryOfAFailedRequest.after_a_failed_request(
                request_rejected: request_rejected, rejections_in_a_row_before: @count,
                failed_attempts_in_a_row: failed_attempts_in_a_row,
                application_asked_for_the_request: application_asked_for_the_request,
                random_fraction: random_fraction, seconds_the_server_asked_to_wait: seconds_the_server_asked_to_wait
              )
            )
          end
        end

        def retry_of_a_failed_poll(
          poll_rejected:, application_asked_for_the_poll:, random_fraction:, polling_interval_seconds:,
          seconds_the_server_asked_to_wait:
        )
          @lock.synchronize do
            keep_the_count_of(
              RetryOfAFailedRequest.after_a_failed_poll(
                poll_rejected: poll_rejected, rejections_in_a_row_before: @count,
                application_asked_for_the_poll: application_asked_for_the_poll, random_fraction: random_fraction,
                polling_interval_seconds: polling_interval_seconds,
                seconds_the_server_asked_to_wait: seconds_the_server_asked_to_wait
              )
            )
          end
        end

        private

        def keep_the_count_of(retry_of_the_request)
          @count = retry_of_the_request.rejections_in_a_row
          retry_of_the_request
        end
      end
    end
  end
end

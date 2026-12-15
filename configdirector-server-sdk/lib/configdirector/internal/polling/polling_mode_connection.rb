# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Polling
      class PollingModeConnection
        OPENING_BY_WHAT_FOLLOWS_THE_POLL = {
          delivery: :values_awaited,
          no_delivery: :values_awaited,
          retry: :first_attempt_failed
        }.freeze

        private_constant :OPENING_BY_WHAT_FOLLOWS_THE_POLL

        def self.for_a_client_with(server_sdk_key:, metadata:, connection_options:, sdk_identity:, logger:)
          endpoint = PollingEndpoint.new(
            url: connection_options.url, server_sdk_key: server_sdk_key, metadata: metadata,
            sdk_identity: sdk_identity
          )
          polling_interval = Connection::PollingInterval.new(configured_seconds: connection_options.polling_interval)
          timing = PollTiming.on_the_clock_of_the_process(
            seconds_between_polls: polling_interval.seconds, seconds_a_poll_may_take: connection_options.timeout
          )

          new(endpoint: endpoint, timing: timing, logger: logger)
        end

        def initialize(endpoint:, timing:, logger:)
          @rejections_in_a_row = Connection::RejectionsInARow.new
          @transport = PollingTransport.new(
            endpoint: endpoint, timing: timing, logger: logger, rejections_in_a_row: @rejections_in_a_row
          )
          @opened_before = false
        end

        def open(report_rejection:, &deliver_payload)
          case Connection::OpeningAtAnInit.of(opened_before: @opened_before, rejections_in_a_row: @rejections_in_a_row)
          when :left_open then return :opened_before
          when :first_opening then @opened_before = true
          when :opening_again_in_a_run_of_rejections then @transport.continue_the_session_without_its_polling_thread
          end
          what_follows_the_poll = @transport.open(report_rejection: report_rejection) do |payload_text|
            deliver_payload.call(Connection::ServerSdkPayloadParser.payload_in(payload_text))
          end

          OPENING_BY_WHAT_FOLLOWS_THE_POLL.fetch(what_follows_the_poll)
        end

        def restart_in_a_forked_process(report_rejection:, &deliver_payload)
          @transport.restart_in_a_forked_process(report_rejection: report_rejection) do |payload_text|
            deliver_payload.call(Connection::ServerSdkPayloadParser.payload_in(payload_text))
          end
        end

        def close
          @transport.close
        end
      end
    end
  end
end

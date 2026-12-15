# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Streaming
      class StreamingModeConnection
        def self.for_a_client_with(server_sdk_key:, metadata:, connection_options:, sdk_identity:, logger:)
          endpoint = StreamEndpoint.new(
            url: connection_options.url, server_sdk_key: server_sdk_key, metadata: metadata,
            sdk_identity: sdk_identity
          )

          new(endpoint, logger)
        end

        def initialize(endpoint, logger, timing: StreamTiming.of_the_protocol)
          @endpoint = endpoint
          @logger = logger
          @timing = timing
          @log = Logging::ClientLog.new(logger, component: "StreamingTransport")
          @rejections_in_a_row = Connection::RejectionsInARow.new
          @transport = new_transport
          @opened_before = false
        end

        def open(report_rejection:, &deliver_payload)
          case Connection::OpeningAtAnInit.of(opened_before: @opened_before, rejections_in_a_row: @rejections_in_a_row)
          when :left_open then return :opened_before
          when :first_opening then @opened_before = true
          when :opening_again_in_a_run_of_rejections then replace_the_transport
          end
          open_a_stream(
            application_asked_for_the_first_request: true, report_rejection: report_rejection, &deliver_payload
          )

          :values_awaited
        end

        def restart_in_a_forked_process(report_rejection:, &deliver_payload)
          @transport = new_transport
          open_a_stream(
            application_asked_for_the_first_request: false, report_rejection: report_rejection, &deliver_payload
          )
        end

        def close
          @transport.close
        end

        private

        def replace_the_transport
          @transport.close
          @transport = new_transport
        end

        def new_transport
          StreamingTransport.new(
            endpoint: @endpoint, logger: @logger, timing: @timing, rejections_in_a_row: @rejections_in_a_row
          )
        end

        def open_a_stream(application_asked_for_the_first_request:, report_rejection:)
          @transport.open(
            application_asked_for_the_first_request: application_asked_for_the_first_request,
            report_rejection: report_rejection
          ) do |event_data|
            payload = payload_or_nothing_in(event_data)
            yield payload unless payload.nil?
          end
        end

        def payload_or_nothing_in(event_data)
          Connection::ServerSdkPayloadParser.payload_in(event_data)
        rescue Connection::NotAServerSdkPayload => e
          @log.debug { "Skipping a message that is not a server SDK payload: #{e.message}" }
          nil
        end
      end
    end
  end
end

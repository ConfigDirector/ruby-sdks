# frozen_string_literal: true

require "configdirector"

first_event_delivered = Queue.new
transport = ConfigDirector::Internal::Streaming::StreamingTransport.new(
  endpoint: ConfigDirector::Internal::Streaming::StreamEndpoint.new(
    url: ARGV.fetch(0), server_sdk_key: "server-sdk-key", metadata: ConfigDirector::Metadata.new,
    sdk_identity: ConfigDirector::Internal::Identity::SdkIdentity.of_the_server_sdk
  ),
  logger: Logger.new(IO::NULL), rejections_in_a_row: ConfigDirector::Internal::Connection::RejectionsInARow.new
)
transport.open(application_asked_for_the_first_request: true, report_rejection: ->(_rejection) {}) do |event_data|
  first_event_delivered << event_data
end
first_event_delivered.pop

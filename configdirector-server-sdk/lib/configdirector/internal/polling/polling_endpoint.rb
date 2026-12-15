# frozen_string_literal: true

require "uri"

module ConfigDirector
  module Internal
    module Polling
      class PollingEndpoint
        def initialize(url:, server_sdk_key:, metadata:, sdk_identity:)
          @poll_uri = URI("#{url.delete_suffix("/")}/server/polling/v1")
          @server_sdk_key = server_sdk_key
          @sdk_identity = sdk_identity
          @meta_context = sdk_identity.meta_context_of_an_application_with(metadata)
        end

        def http_session
          Connection::HttpSession.to(@poll_uri).tap { |http_session| http_session.ignore_eof = false }
        end

        def json_post_of_a_poll(session_id:, last_update_timestamp:)
          Connection::JsonPostRequest.to(
            @poll_uri, @sdk_identity,
            {
              serverSdkKey: @server_sdk_key, sessionId: session_id, metaContext: @meta_context,
              lastUpdateTimestamp: last_update_timestamp
            }.compact
          )
        end

        def rejection_detail_in(answer_body)
          RejectionDetail.of(answer_body, server_sdk_key_to_hide: @server_sdk_key)
        end
      end
    end
  end
end

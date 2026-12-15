# frozen_string_literal: true

require_relative "../support/client_of_the_scripted_sdk_server"
require_relative "../support/elapsed_seconds"
require_relative "../support/waiting"

RSpec.describe "A client whose requests ConfigDirector rejects" do
  include ElapsedSeconds

  include_context "with a client of the scripted SDK server"

  let(:payload_serving_monday) { full_payload_text(configs: [wire_config("day-of-the-week", "Monday")]) }
  let(:payload_serving_tuesday) { full_payload_text(configs: [wire_config("day-of-the-week", "Tuesday")]) }
  let(:pauses_requested) { Queue.new }
  let(:pauses_ended) { Queue.new }
  let(:pause_the_test_ends) do
    lambda do |seconds|
      pauses_requested << seconds
      pauses_ended.pop
    end
  end
  let(:endpoint_options) do
    {
      url: sdk_server.url, server_sdk_key: "server-sdk-key", metadata: ConfigDirector::Metadata.new,
      sdk_identity: ConfigDirector::Internal::Identity::SdkIdentity.of_the_server_sdk
    }
  end

  def client_over(connection, mode:, timeout:, hooks:)
    client = ConfigDirector::ConfigDirectorClient.new(
      connection: connection, telemetry: ConfigDirector::Internal::Telemetry::DiscardedTelemetry.new, mode: mode,
      timeout: timeout, metadata: ConfigDirector::Metadata.new, logger: logger, hooks: hooks
    )
    clients_created << client
    client
  end

  def streaming_client_whose_pauses_the_test_ends(timeout: 30, hooks: ConfigDirector::ClientHooks.new)
    timing = ConfigDirector::Internal::Streaming::StreamTiming.of_the_protocol.with(
      pause_before_reconnecting: pause_the_test_ends, random_fraction: -> { 0.5 }
    )
    connection = ConfigDirector::Internal::Streaming::StreamingModeConnection.new(
      ConfigDirector::Internal::Streaming::StreamEndpoint.new(**endpoint_options), logger, timing: timing
    )

    client_over(connection, mode: "streaming", timeout: timeout, hooks: hooks)
  end

  def polling_client_whose_pauses_the_test_ends(timeout: 30, hooks: ConfigDirector::ClientHooks.new)
    timing = ConfigDirector::Internal::Polling::PollTiming.on_the_clock_of_the_process(
      seconds_between_polls: 30, seconds_a_poll_may_take: 5
    ).with(pause_before_the_next_poll: pause_the_test_ends, random_fraction: -> { 0.5 })
    connection = ConfigDirector::Internal::Polling::PollingModeConnection.new(
      endpoint: ConfigDirector::Internal::Polling::PollingEndpoint.new(**endpoint_options), timing: timing,
      logger: logger
    )

    client_over(connection, mode: "polling", timeout: timeout, hooks: hooks)
  end

  def connection_errors_received_by(client)
    connection_errors = Queue.new
    client.on(:connection_error) { |event| connection_errors << event.error }
    connection_errors
  end

  def init_answered_with(client, status:, body: "", request_path: ScriptedSdkServer::STREAM_PATH)
    initializing = start_init_of(client)
    sdk_server.next_request_to(request_path).answer(status: status, body: body)
    initializing.join(10)
  end

  def end_the_next_pause
    pause = pauses_requested.pop(timeout: 5)
    pauses_ended << :ended
    pause
  end

  describe "in streaming mode" do
    it "becomes ready and calls its client_ready handlers once a retry after a rejected connect is accepted" do
      client = streaming_client_whose_pauses_the_test_ends
      client_ready_calls = Queue.new
      client.on(:client_ready) { client_ready_calls << :called }
      init_answered_with(client, status: 401)

      pause_before_the_retry = end_the_next_pause

      expect(pause_before_the_retry).to eq(45)
      expect(client.ready?).to be(false)

      retried_request = sdk_server.next_stream_request
      retried_request.open_event_stream
      retried_request.send_event(payload_serving_monday)

      expect(client_ready_calls.pop(timeout: 5)).to eq(:called)
      expect(client.ready?).to be(true)
      expect(client.get_value("day-of-the-week", "Sunday")).to eq("Monday")
    end

    it "returns from init at once with one error naming the status and the next wait, and calls its " \
       "connection_error handlers once" do
      client = streaming_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      pending_init = Thread.new { seconds_taken { client.init } }

      sdk_server.next_stream_request.answer(status: 401)

      expect(pending_init.value).to be < 10
      expect(client.ready?).to be(false)
      expect(logger.messages_at(:error)).to eq(
        ["[StreamingTransport] Connection failed with status: 401. The client will try again in 45 seconds."]
      )
      expect(connection_errors.pop(timeout: 5).status).to eq(401)
      expect(connection_errors).to be_empty
      expect(logger.messages_at(:warn)).to be_empty
    end

    it "logs a later rejection in a row as one warning naming the next wait and calls no handler" do
      client = streaming_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      init_answered_with(client, status: 401)
      end_the_next_pause

      sdk_server.next_stream_request.answer(status: 401)
      pause_after_the_second_rejection = pauses_requested.pop(timeout: 5)

      expect(pause_after_the_second_rejection).to eq(90)
      expect(logger.messages_at(:warn)).to eq(
        ["[StreamingTransport] Connection failed with status: 401 again. The client will try again in 2 minutes."]
      )
      expect(logger.messages_at(:error).length).to eq(1)
      expect(connection_errors.size).to eq(1)
    end

    it "reports in full a rejection that follows a stream it opened, and keeps serving its values" do
      client = streaming_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      init_answered_with(client, status: 401)
      end_the_next_pause
      stream_request = sdk_server.next_stream_request
      stream_request.open_event_stream
      stream_request.send_event(payload_serving_monday)
      connection_errors.pop(timeout: 5)

      stream_request.end_event_stream
      end_the_next_pause
      sdk_server.next_stream_request.answer(status: 403)

      expect(connection_errors.pop(timeout: 5).status).to eq(403)
      expect(pauses_requested.pop(timeout: 5)).to eq(45)
      expect(logger.messages_at(:error).length).to eq(2)
      expect(logger.messages_at(:warn)).to be_empty
      expect(client.get_value("day-of-the-week", "Sunday")).to eq("Monday")
    end

    it "connects at once when init is called again while it waits after a rejection, and reports a rejection " \
       "of that attempt in full" do
      client = streaming_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      init_answered_with(client, status: 401)
      pauses_requested.pop(timeout: 5)

      initializing_again = start_init_of(client)
      request_of_the_later_init = sdk_server.request_to(ScriptedSdkServer::STREAM_PATH, within: 5)

      expect(request_of_the_later_init).not_to be_nil

      request_of_the_later_init.answer(status: 401)
      initializing_again.join(10)

      expect(Array.new(2) { connection_errors.pop(timeout: 5)&.status }).to eq([401, 401])
      expect(logger.messages_at(:error)).to eq(
        ["[StreamingTransport] Connection failed with status: 401. The client will try again in 45 seconds.",
         "[StreamingTransport] Connection failed with status: 401. The client will try again in 2 minutes."]
      )
      expect(pauses_requested.pop(timeout: 5)).to eq(90)
    end

    it "becomes ready when the connect of a later init is accepted, and leaves the earlier wait without a retry" do
      client = streaming_client_whose_pauses_the_test_ends
      init_answered_with(client, status: 401)
      pauses_requested.pop(timeout: 5)

      initializing_again = start_init_of(client)
      stream_request = sdk_server.next_stream_request
      stream_request.open_event_stream
      stream_request.send_event(payload_serving_monday)
      initializing_again.join(10)
      pauses_ended << :ended

      expect(client.get_value("day-of-the-week", "Sunday")).to eq("Monday")
      expect(sdk_server.receives_a_request_to?(ScriptedSdkServer::STREAM_PATH, within: 0.3)).to be(false)
      expect(sdk_threads_alive.map(&:name)).to contain_exactly("configdirector-streaming", "configdirector-heartbeat")
    end

    it "opens no second stream when init is called again after a retry was accepted" do
      client = streaming_client_whose_pauses_the_test_ends
      init_answered_with(client, status: 401)
      end_the_next_pause
      stream_request = sdk_server.next_stream_request
      stream_request.open_event_stream
      stream_request.send_event(payload_serving_monday)
      Waiting.wait_up_to(5) { client.ready? }

      client.init

      expect(sdk_server.receives_a_request_to?(ScriptedSdkServer::STREAM_PATH, within: 0.3)).to be(false)
    end

    it "sends no further request when it is closed from a connection_error handler" do
      client = streaming_client_whose_pauses_the_test_ends
      client.on(:connection_error) { |_event| client.close }

      init_answered_with(client, status: 401)
      Waiting.wait_up_to(5) { client.closed? }

      expect(pauses_requested.pop(timeout: 0.3)).to be_nil
    end

    it "connects again at once when a connection_error handler calls init, and leaves no retry of the rejected " \
       "connection behind" do
      client = streaming_client_whose_pauses_the_test_ends
      client.on(:connection_error) { |_event| client.init }
      init_answered_with(client, status: 401)

      stream_request = sdk_server.next_stream_request
      stream_request.open_event_stream
      stream_request.send_event(payload_serving_monday)
      Waiting.wait_up_to(5) { client.ready? }

      expect(client.get_value("day-of-the-week", "Sunday")).to eq("Monday")
      expect(pauses_requested.pop(timeout: 0.3)).to be_nil
    end
  end

  describe "in polling mode" do
    it "polls again after the longer of its polling interval and the rejection wait, and serves the values of " \
       "the poll accepted" do
      client = polling_client_whose_pauses_the_test_ends
      init_answered_with(client, status: 404, request_path: ScriptedSdkServer::POLLING_PATH)

      pause_before_the_retry = end_the_next_pause

      expect(pause_before_the_retry).to eq(45)
      expect(client.ready?).to be(false)

      sdk_server.next_poll_request.answer(status: 200, body: payload_serving_monday)

      expect(pauses_requested.pop(timeout: 5)).to eq(30)
      expect(client.ready?).to be(true)
      expect(client.get_value("day-of-the-week", "Sunday")).to eq("Monday")
    end

    it "returns from init at once with one error naming the status, the answer and the next wait, and calls its " \
       "connection_error handlers once" do
      client = polling_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      pending_init = Thread.new { seconds_taken { client.init } }

      sdk_server.next_poll_request.answer(status: 404, body: "no such key")

      expect(pending_init.value).to be < 10
      expect(client.ready?).to be(false)
      expect(logger.messages_at(:error)).to eq(
        ["[PollingTransport] Connection failed with status: 404 (no such key). " \
         "The client will try again in 45 seconds."]
      )
      expect(connection_errors.pop(timeout: 5).status).to eq(404)
      expect(connection_errors).to be_empty
    end

    it "logs a later rejected poll in a row as one warning naming the next wait and calls no handler" do
      client = polling_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      init_answered_with(client, status: 404, request_path: ScriptedSdkServer::POLLING_PATH)
      end_the_next_pause

      sdk_server.next_poll_request.answer(status: 404, body: "no such key")

      expect(pauses_requested.pop(timeout: 5)).to eq(90)
      expect(logger.messages_at(:warn)).to eq(
        ["[PollingTransport] Connection failed with status: 404 (no such key) again. " \
         "The client will try again in 2 minutes."]
      )
      expect(connection_errors.size).to eq(1)
    end

    it "polls at once when init is called again while it waits after a rejected poll, and reports a rejection " \
       "of that poll in full" do
      client = polling_client_whose_pauses_the_test_ends
      connection_errors = connection_errors_received_by(client)
      init_answered_with(client, status: 404, request_path: ScriptedSdkServer::POLLING_PATH)
      pauses_requested.pop(timeout: 5)

      initializing_again = start_init_of(client)
      poll_of_the_later_init = sdk_server.request_to(ScriptedSdkServer::POLLING_PATH, within: 5)

      expect(poll_of_the_later_init).not_to be_nil

      poll_of_the_later_init.answer(status: 401)
      initializing_again.join(10)

      expect(Array.new(2) { connection_errors.pop(timeout: 5)&.status }).to eq([404, 401])
      expect(pauses_requested.pop(timeout: 5)).to eq(90)
    end

    it "sends no further poll when it is closed from a connection_error handler on its polling thread" do
      client = polling_client_whose_pauses_the_test_ends
      client.on(:connection_error) { |_event| client.close }
      init_answered_with(
        client, status: 200, body: payload_serving_monday, request_path: ScriptedSdkServer::POLLING_PATH
      )
      end_the_next_pause

      sdk_server.next_poll_request.answer(status: 401)
      Waiting.wait_up_to(5) { client.closed? }

      expect(pauses_requested.pop(timeout: 0.3)).to be_nil
    end

    it "polls at once and keeps polling on its interval when a connection_error handler on its polling thread " \
       "calls init" do
      client = polling_client_whose_pauses_the_test_ends
      client.on(:connection_error) { |_event| client.init }
      init_answered_with(
        client, status: 200, body: payload_serving_monday, request_path: ScriptedSdkServer::POLLING_PATH
      )
      end_the_next_pause
      sdk_server.next_poll_request.answer(status: 401)

      poll_sent_by_the_init = sdk_server.request_to(ScriptedSdkServer::POLLING_PATH, within: 5)

      expect(poll_sent_by_the_init).not_to be_nil

      poll_sent_by_the_init.answer(status: 200, body: payload_serving_tuesday)

      expect(pauses_requested.pop(timeout: 5)).to eq(30)
      expect(pauses_requested.pop(timeout: 0.3)).to be_nil
      expect(client.get_value("day-of-the-week", "Sunday")).to eq("Tuesday")
    end

    it "polls again after its polling interval when a poll fails without being rejected" do
      client = polling_client_whose_pauses_the_test_ends
      init_answered_with(client, status: 503, request_path: ScriptedSdkServer::POLLING_PATH)

      expect(pauses_requested.pop(timeout: 5)).to eq(30)
    end
  end
end

# frozen_string_literal: true

RSpec.describe ConfigDirector::Internal::Telemetry::TelemetryReportSizeLimit do
  let(:tracked_event) { { name: "checkout-completed", happenedAt: "2026-12-11T10:00:05.000Z" } }

  let(:invalid_context_submission) do
    {
      startTime: "2026-12-11T10:00:00.000Z", endTime: "2026-12-11T10:00:30.000Z", count: 3,
      event: { reason: "invalid-context-kind", kindSample: "Tenant" }
    }
  end

  def json_text_of(value)
    ConfigDirector::Internal::Telemetry::CompactJsonText.of(value)
  end

  def evaluation_of(key, count: 1)
    {
      startTime: "2026-12-11T10:00:00.000Z", endTime: "2026-12-11T10:00:30.000Z", count: count,
      event: {
        key: key, type: "string", defaultValue: { value: "あ" * 500 }, requestedType: "String",
        evaluatedValue: { value: "い" * 500 }, usedDefault: false, evaluationReason: "found-match"
      }
    }
  end

  def context_of(identifier)
    { id: identifier, kind: "user", traits: { plan: "pro" } }
  end

  def wire_report_of(evaluations, captured_contexts, app_name: "", dropped_evaluations: 7, dropped_captured_contexts: 2)
    {
      serverSdkKey: "server-sdk-key", metaContext: { sdkName: "tests", sdkVersion: "1.0.0", appName: app_name },
      discreteEvents: { capturedContexts: captured_contexts, trackedEvents: [tracked_event] },
      aggregatedEvents: { evaluatedConfig: evaluations, invalidContext: [invalid_context_submission] },
      droppedEvents: { evaluatedConfig: dropped_evaluations, capturedContexts: dropped_captured_contexts }
    }
  end

  def evaluations_of_about(bytes)
    bytes_per_entry = json_text_of(evaluation_of("config-0000")).bytesize
    Array.new((bytes.to_f / bytes_per_entry).ceil) { |index| evaluation_of(format("config-%04d", index)) }
  end

  def wire_report_of_exactly(bytes)
    contexts = [context_of("user-a"), context_of("user-b")]
    evaluations = evaluations_of_about(9_000_000)
    padding = bytes - json_text_of(wire_report_of(evaluations, contexts)).bytesize
    wire_report_of(evaluations, contexts, app_name: "a" * padding)
  end

  def report_sent_in(bounded_report)
    JSON.parse(bounded_report.body)
  end

  def evaluations_sent_in(bounded_report)
    report_sent_in(bounded_report).fetch("aggregatedEvents").fetch("evaluatedConfig")
  end

  def captured_contexts_sent_in(bounded_report)
    report_sent_in(bounded_report).fetch("discreteEvents").fetch("capturedContexts")
  end

  def dropped_counts_sent_in(bounded_report)
    report_sent_in(bounded_report).fetch("droppedEvents")
  end

  it "writes a report under the limit as the SDK wrote every report before, and leaves nothing out" do
    report = wire_report_of([evaluation_of("config-a", count: 2)], [context_of("user-a")])

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report.outcome).to eq(:whole)
    expect(bounded_report.body).to eq(json_text_of(report))
  end

  it "writes a captured context with traits nested 100 levels deep as the SDK wrote every report before" do
    traits_nested_100_levels = (1..99).reduce({ plan: "pro" }) { |traits, _level| { nested: traits } }
    report = wire_report_of(
      [evaluation_of("config-a")], [{ id: "user-a", kind: "user", traits: traits_nested_100_levels }]
    )

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report.body).to eq(json_text_of(report))
  end

  it "sends a report of exactly 10,485,760 bytes whole" do
    report = wire_report_of_exactly(10_485_760)

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report.outcome).to eq(:whole)
    expect(bounded_report.body.bytesize).to eq(10_485_760)
  end

  it "leaves the last captured context out of a report one byte over the limit and counts it as dropped" do
    report = wire_report_of_exactly(10_485_761)

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report).to have_attributes(
      outcome: :entries_left_out, evaluations_left_out: 0, captured_contexts_left_out: 1
    )
    expect(bounded_report.body.bytesize).to be <= 10_485_760
    expect(captured_contexts_sent_in(bounded_report)).to eq(
      [{ "id" => "user-a", "kind" => "user", "traits" => { "plan" => "pro" } }]
    )
    expect(evaluations_sent_in(bounded_report).length).to eq(
      report.fetch(:aggregatedEvents).fetch(:evaluatedConfig).length
    )
    expect(dropped_counts_sent_in(bounded_report)).to eq("evaluatedConfig" => 7, "capturedContexts" => 3)
  end

  it "keeps the tracked events, the invalid context submissions and the first evaluations, drops every captured " \
     "context before any evaluation and counts an aggregated entry by the evaluations it stands for" do
    evaluations = evaluations_of_about(12_000_000).each_with_index.map do |entry, index|
      entry.merge(count: index + 1)
    end
    report = wire_report_of(evaluations, [context_of("user-a"), context_of("user-b")])

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report.body.bytesize).to be <= 10_485_760
    body = report_sent_in(bounded_report)
    keys_sent = body.fetch("aggregatedEvents").fetch("evaluatedConfig").map { |entry| entry["event"]["key"] }
    expect(keys_sent.length).to be_between(1, evaluations.length - 1)
    expect(keys_sent).to eq(evaluations.first(keys_sent.length).map { |entry| entry.fetch(:event).fetch(:key) })
    expect(body.fetch("discreteEvents").fetch("trackedEvents")).to eq([JSON.parse(json_text_of(tracked_event))])
    expect(body.fetch("discreteEvents").fetch("capturedContexts")).to eq([])
    expect(body.fetch("aggregatedEvents").fetch("invalidContext")).to eq(
      [JSON.parse(json_text_of(invalid_context_submission))]
    )
    evaluations_left_out = evaluations.drop(keys_sent.length).sum { |entry| entry.fetch(:count) }
    expect(bounded_report).to have_attributes(
      outcome: :entries_left_out, evaluations_left_out: evaluations_left_out, captured_contexts_left_out: 2
    )
    expect(body.fetch("droppedEvents")).to eq("evaluatedConfig" => 7 + evaluations_left_out, "capturedContexts" => 4)
    expect(body.fetch("serverSdkKey")).to eq("server-sdk-key")
  end

  it "fits one more evaluation when the next entry is exactly the room left" do
    evaluations = evaluations_of_about(9_000_000)
    last_evaluation = evaluation_of("config-last", count: 3)
    room_for_the_last = json_text_of(last_evaluation).bytesize + ",".bytesize
    padding = 10_485_760 - json_text_of(wire_report_of(evaluations, [])).bytesize - room_for_the_last
    report = wire_report_of([*evaluations, last_evaluation], [context_of("user-a")], app_name: "a" * padding)

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report).to have_attributes(
      outcome: :entries_left_out, evaluations_left_out: 0, captured_contexts_left_out: 1
    )
    expect(bounded_report.body.bytesize).to eq(10_485_760)
    expect(evaluations_sent_in(bounded_report).length).to eq(evaluations.length + 1)
  end

  it "leaves one more evaluation out when the digits the dropped count gains would take the report past the limit" do
    evaluations = evaluations_of_about(9_000_000)
    padding = 10_485_760 - json_text_of(wire_report_of(evaluations, [])).bytesize
    report = wire_report_of([*evaluations, evaluation_of("config-last", count: 1_000_000)], [], app_name: "a" * padding)

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report).to have_attributes(
      outcome: :entries_left_out, evaluations_left_out: 1_000_001, captured_contexts_left_out: 0
    )
    expect(bounded_report.body.bytesize).to be <= 10_485_760
    expect(evaluations_sent_in(bounded_report).length).to eq(evaluations.length - 1)
    expect(dropped_counts_sent_in(bounded_report)).to eq("evaluatedConfig" => 1_000_008, "capturedContexts" => 2)
  end

  it "leaves one more evaluation out when the digits the captured contexts' dropped count gains as every captured " \
     "context is left out would take the report past the limit" do
    evaluations = evaluations_of_about(9_000_000)
    report_holding_only_the_evaluations = wire_report_of(evaluations, [], dropped_captured_contexts: 9_999)
    padding = 10_485_760 - json_text_of(report_holding_only_the_evaluations).bytesize
    report = wire_report_of(
      [*evaluations, evaluation_of("config-last")], [context_of("user-a")],
      app_name: "a" * padding, dropped_captured_contexts: 9_999
    )

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report).to have_attributes(
      outcome: :entries_left_out, evaluations_left_out: 2, captured_contexts_left_out: 1
    )
    expect(bounded_report.body.bytesize).to be <= 10_485_760
    expect(evaluations_sent_in(bounded_report).length).to eq(evaluations.length - 1)
    expect(dropped_counts_sent_in(bounded_report)).to eq("evaluatedConfig" => 9, "capturedContexts" => 10_000)
  end

  it "leaves one more captured context out when the digits its dropped count gains would take the report past " \
     "the limit" do
    evaluations = evaluations_of_about(9_000_000)
    report_holding_one_context = wire_report_of(evaluations, [context_of("user-a")], dropped_captured_contexts: 9_999)
    padding = 10_485_760 - json_text_of(report_holding_one_context).bytesize
    report = wire_report_of(
      evaluations, [context_of("user-a"), context_of("user-b")],
      app_name: "a" * padding, dropped_captured_contexts: 9_999
    )

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report).to have_attributes(
      outcome: :entries_left_out, evaluations_left_out: 0, captured_contexts_left_out: 2
    )
    expect(bounded_report.body.bytesize).to be <= 10_485_760
    expect(captured_contexts_sent_in(bounded_report)).to eq([])
    expect(dropped_counts_sent_in(bounded_report)).to eq("evaluatedConfig" => 7, "capturedContexts" => 10_001)
  end

  it "keeps a dropped count at the largest the SDK server reads when what it leaves out would pass it" do
    evaluations = evaluations_of_about(12_000_000)
    report = wire_report_of(evaluations, [], dropped_evaluations: 2_147_483_640)

    bounded_report = described_class.bounded_report_of(report)

    expect(bounded_report.body.bytesize).to be <= 10_485_760
    expect(dropped_counts_sent_in(bounded_report).fetch("evaluatedConfig")).to eq(2_147_483_647)
  end
end

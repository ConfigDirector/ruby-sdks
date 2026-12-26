# frozen_string_literal: true

require_relative "../support/client_of_the_scripted_sdk_server"
require_relative "../support/wire_prerequisites"

RSpec.describe "A client's configs with prerequisites" do
  include WirePrerequisites

  include_context "with a client of the scripted SDK server"

  let(:ana) { ConfigDirector::Context.new(id: "ana", traits: { "betaTester" => "true", "plan" => "team" }) }
  let(:ben) { ConfigDirector::Context.new(id: "ben", traits: { "betaTester" => "true", "plan" => "free" }) }
  let(:cleo) { ConfigDirector::Context.new(id: "cleo", traits: { "plan" => "team" }) }
  let(:dev) { ConfigDirector::Context.new(id: "dev", traits: { "staff" => "true" }) }
  let(:segments) do
    {
      "beta-testers" => wire_segment_of_contexts_with_trait("/betaTester", "true"),
      "team-plan" => wire_segment_of_contexts_with_trait("/plan", "team"),
      "internal-staff" => wire_segment_of_contexts_with_trait("/staff", "true")
    }
  end
  let(:new_checkout) do
    wire_config(
      "new-checkout", "false", type: "boolean",
                               rules: [wire_rule_serving("true", conditions: [wire_segment_condition("beta-testers")])]
    )
  end
  let(:express_pay) do
    with_prerequisites(
      wire_config(
        "express-pay", "false",
        type: "boolean",
        rules: [
          wire_rule_serving("true", conditions: [wire_segment_condition("team-plan")]),
          wire_rule_serving("true", conditions: [wire_segment_condition("internal-staff")])
        ]
      ),
      wire_prerequisite("new-checkout", "is one of", "true"), not_met_value: "false"
    )
  end
  let(:checkout_copy) do
    variations = [
      { "id" => "treatment", "name" => "Treatment", "value" => "Pay now" },
      { "id" => "holdout", "name" => "Holdout", "value" => "Buy" }
    ]
    with_prerequisites(
      wire_config("checkout-copy", "Order", rules: [wire_rollout_to_everyone("Pay now")], variations: variations),
      wire_prerequisite("new-checkout", "is one of", "true"), not_met_value: "Buy", not_met_variation_id: "holdout"
    )
  end

  def client_serving(*configs)
    client, = streaming_client_initialized_with(full_payload_text(configs: configs, segments: segments))
    client
  end

  def chain_of_configs(length)
    dependent_configs = (1...length).map do |position|
      wire_config_requiring("config-#{position + 1}", "config-#{position}")
    end

    [*dependent_configs, wire_config("config-#{length}", "on")]
  end

  def evaluations_reported_by_closing(client)
    client.close
    report = sdk_server.next_telemetry_request(within: 0).json

    report.fetch("aggregatedEvents").fetch("evaluatedConfig")
  end

  describe "when read" do
    it "serve the matching rule's value to a context that meets the prerequisite" do
      evaluation = client_serving(new_checkout, express_pay).evaluate("express-pay", false, ana)

      expect(evaluation).to eq(
        ConfigDirector::ConfigEvaluation.new(
          key: "express-pay", value: true, default_value: false, reason: "found-match", value_id: "value-id-of-true",
          context: ana
        )
      )
    end

    it "serve the default targeting rule value to a context that meets the prerequisite and matches no rule" do
      evaluation = client_serving(new_checkout, express_pay).evaluate("express-pay", true, ben)

      expect(evaluation).to eq(
        ConfigDirector::ConfigEvaluation.new(
          key: "express-pay", value: false, default_value: false, reason: "found-match",
          value_id: "value-id-of-express-pay", context: ben
        )
      )
    end

    it "serve the not-met value, not the in-code default value, to a context that fails the prerequisite" do
      evaluation = client_serving(new_checkout, express_pay).evaluate("express-pay", true, cleo)

      expect(evaluation).to eq(
        ConfigDirector::ConfigEvaluation.new(
          key: "express-pay", value: false, default_value: false, reason: "prerequisite-not-met",
          value_id: "not-met-value-id-of-express-pay", context: cleo
        )
      )
    end

    it "serve the not-met value to a context in a segment of their own rules that fails the prerequisite" do
      evaluation = client_serving(new_checkout, express_pay).evaluate("express-pay", true, dev)

      expect(evaluation.value).to be(false)
      expect(evaluation.reason).to eq("prerequisite-not-met")
    end

    it "return the not-met value from get_value" do
      expect(client_serving(new_checkout, express_pay).get_value("express-pay", true, cleo)).to be(false)
    end

    it "carry the variation of the not-met value" do
      evaluation = client_serving(new_checkout, checkout_copy).evaluate("checkout-copy", "none", cleo)

      expect(evaluation.value).to eq("Buy")
      expect(evaluation.variation).to eq(ConfigDirector::Variation.new(id: "holdout", name: "Holdout"))
    end

    it "serve the not-met value when the client does not hold the prerequisite config" do
      evaluation = client_serving(express_pay).evaluate("express-pay", true, ana)

      expect(evaluation.value).to be(false)
      expect(evaluation.reason).to eq("prerequisite-not-met")
    end

    it "run the targeting rules of a chain of five configs" do
      evaluation = client_serving(*chain_of_configs(5)).evaluate("config-1", "none")

      expect(evaluation.value).to eq("on")
      expect(evaluation.reason).to eq("found-match")
    end

    it "serve the not-met value for a chain of six configs" do
      evaluation = client_serving(*chain_of_configs(6)).evaluate("config-1", "none")

      expect(evaluation.value).to eq("not-met")
      expect(evaluation.reason).to eq("prerequisite-not-met")
    end

    it "return the in-code default value when the not-met value cannot be read as its class" do
      evaluation = client_serving(new_checkout, express_pay).evaluate("express-pay", "none", cleo)

      expect(evaluation.value).to eq("none")
      expect(evaluation.default_value?).to be(true)
      expect(evaluation.reason).to eq("type-mismatch")
    end

    it "read a not-met value that is a JSON number as its text" do
      columns = with_prerequisites(
        wire_config("columns", "4", type: "integer"), wire_prerequisite("page-size", "is one of", "50"),
        not_met_value: 2
      )

      expect(client_serving(wire_config("page-size", "25", type: "integer"), columns).get_value("columns", 0)).to eq(2)
    end

    it "compare a target value that is a JSON number by its text" do
      rows = with_prerequisites(
        wire_config("rows", "8", type: "integer"), wire_prerequisite("page-size", "is one of", 25), not_met_value: "1"
      )

      expect(client_serving(wire_config("page-size", "25", type: "integer"), rows).get_value("rows", 0)).to eq(8)
    end

    it "run the targeting rules when the list of prerequisites is empty" do
      theme = with_prerequisites(wire_config("theme", "dark"), not_met_value: "light")

      evaluation = client_serving(theme).evaluate("theme", "none")

      expect(evaluation.value).to eq("dark")
      expect(evaluation.reason).to eq("found-match")
    end
  end

  describe "that cannot be read" do
    def reason_of_theme_with(malformed_prerequisite)
      theme = with_prerequisites(wire_config("theme", "dark"), malformed_prerequisite, not_met_value: "light")

      client_serving(theme).evaluate("theme", "none").reason
    end

    it "are left out for a prerequisite without a config ID" do
      reason = reason_of_theme_with({ "operator" => "is one of", "targetValues" => ["true"] })

      expect(reason).to eq("config-state-missing")
      expect(logger.messages_at(:warn)).to include(a_string_including("a prerequisite has no configId"))
    end

    it "are left out for a prerequisite without an operator" do
      reason = reason_of_theme_with({ "configId" => "id-of-new-checkout", "targetValues" => ["true"] })

      expect(reason).to eq("config-state-missing")
      expect(logger.messages_at(:warn)).to include(a_string_including("a prerequisite has no operator"))
    end

    it "are left out for a prerequisite whose target value is an object" do
      reason = reason_of_theme_with(wire_prerequisite("new-checkout", "is one of", { "value" => "true" }))

      expect(reason).to eq("config-state-missing")
      expect(logger.messages_at(:warn)).to include(
        a_string_including("a prerequisite has a target value that is not text")
      )
    end

    it "are left out for a prerequisite that is not an object" do
      reason = reason_of_theme_with("new-checkout")

      expect(reason).to eq("config-state-missing")
      expect(logger.messages_at(:warn)).to include(a_string_including("a prerequisite is not an object"))
    end
  end

  describe "when evaluations are observed" do
    it "call the config_evaluated handlers once, for the config that was read" do
      client = client_serving(new_checkout, express_pay)
      evaluations = []
      client.on(:config_evaluated) { |event| evaluations << event.evaluation }

      client.get_value("express-pay", true, cleo)

      expect(evaluations).to eq(
        [ConfigDirector::ConfigEvaluation.new(
          key: "express-pay", value: false, default_value: false, reason: "prerequisite-not-met",
          value_id: "not-met-value-id-of-express-pay", context: cleo
        )]
      )
    end

    it "report one evaluation, of the config that was read, with the not-met value and the reason" do
      client = client_serving(new_checkout, express_pay)
      client.get_value("express-pay", true, cleo)

      evaluations = evaluations_reported_by_closing(client)

      expect(evaluations.map { |evaluation| evaluation.fetch("count") }).to eq([1])
      expect(evaluations.first.fetch("event")).to eq(
        "contextId" => "cleo", "contextKind" => "user", "key" => "express-pay", "type" => "boolean",
        "defaultValue" => { "value" => "true" }, "requestedType" => "Boolean",
        "evaluatedValue" => { "value" => "false" }, "evaluatedValueId" => "not-met-value-id-of-express-pay",
        "usedDefault" => false, "evaluationReason" => "prerequisite-not-met"
      )
    end

    it "report the variation of the not-met value and no rule or share of the rollout never reached" do
      client = client_serving(new_checkout, checkout_copy)
      client.get_value("checkout-copy", "none", cleo)

      event = evaluations_reported_by_closing(client).first.fetch("event")

      expect(event.fetch("variationId")).to eq("holdout")
      expect(event).not_to include("ruleId")
      expect(event).not_to include("shareId")
    end

    it "report the rule and share of the rollout when the prerequisite is met" do
      client = client_serving(new_checkout, checkout_copy)
      client.get_value("checkout-copy", "none", ana)

      event = evaluations_reported_by_closing(client).first.fetch("event")

      expect(event).to include(
        "ruleId" => "rollout-of-Pay now", "shareId" => "share-of-Pay now", "evaluationReason" => "found-match"
      )
    end
  end

  describe "in get_all_configs" do
    it "have the not-met value with its variation and no rule or share" do
      states = client_serving(new_checkout, checkout_copy).get_all_configs(context: cleo)

      expect(states.fetch("checkout-copy")).to eq(
        ConfigDirector::ConfigState.new(
          id: "id-of-checkout-copy", key: "checkout-copy", type: "string", value: "Buy",
          value_id: "not-met-value-id-of-checkout-copy",
          variation: ConfigDirector::Variation.new(id: "holdout", name: "Holdout"), rule_id: nil, share_id: nil
        )
      )
    end

    it "check a prerequisite config that the requested keys leave out" do
      states = client_serving(new_checkout, express_pay).get_all_configs(context: ana, config_keys: ["express-pay"])

      expect(states.transform_values(&:value)).to eq("express-pay" => "true")
    end
  end

  describe "when an update arrives" do
    def update_received_when(first_configs, update_text, first_segments: {})
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(configs: first_configs, segments: first_segments)
      )
      updates = updates_received_by(client)
      stream_request.send_event(update_text)

      updates.pop(timeout: 5)
    end

    def update_with(keys:, removed_keys: [])
      ConfigDirector::ConfigsUpdatedEvent.new(keys: keys, removed_keys: removed_keys)
    end

    it "call the watches of a config whose prerequisite config is all the update carries" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(
          configs: [wire_config_requiring("new-checkout", "express-pay"), wire_config("new-checkout", "off")]
        )
      )
      values_watched = Queue.new
      client.watch("express-pay", "none") { |value| values_watched << value }

      stream_request.send_event(delta_payload_text(configs: [wire_config("new-checkout", "on")]))

      expect(values_watched.pop(timeout: 5)).to eq("on")
    end

    it "keep the prerequisites of a config the update does not carry" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(
          configs: [wire_config_requiring("new-checkout", "express-pay"), wire_config("new-checkout", "on")]
        )
      )
      updates = updates_received_by(client)

      stream_request.send_event(delta_payload_text(configs: [wire_config("new-checkout", "off")]))
      updates.pop(timeout: 5)

      expect(client.get_value("express-pay", "none")).to eq("not-met")
    end

    it "run the targeting rules of a config that a full update sends without prerequisites" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(configs: [wire_config_requiring("new-checkout", "express-pay")])
      )
      updates = updates_received_by(client)

      stream_request.send_event(full_payload_text(configs: [wire_config("express-pay", "on")]))
      updates.pop(timeout: 5)

      expect(client.get_value("express-pay", "none")).to eq("on")
    end

    it "serve the updated value of a renamed config whose old key still has the same ID" do
      renamed_config = wire_config("checkout-v2", "off").merge("id" => "id-of-the-renamed-config")
      old_key_of_the_config = wire_config("old-checkout", "off").merge("id" => "id-of-the-renamed-config")
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(configs: [renamed_config, old_key_of_the_config])
      )
      updates = updates_received_by(client)

      stream_request.send_event(
        delta_payload_text(
          configs: [wire_config("checkout-v2", "on").merge("id" => "id-of-the-renamed-config")]
        )
      )
      updates.pop(timeout: 5)

      expect(client.get_value("checkout-v2", "none")).to eq("on")
    end

    it "check a prerequisite on a renamed config against the update that carried only its current key" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(
          configs: [
            wire_config_requiring("new-checkout", "express-pay"),
            wire_config("new-checkout", "off"),
            wire_config("old-checkout", "off").merge("id" => "id-of-new-checkout")
          ]
        )
      )
      updates = updates_received_by(client)

      stream_request.send_event(delta_payload_text(configs: [wire_config("new-checkout", "on")]))
      updates.pop(timeout: 5)

      expect(client.get_value("new-checkout", "none")).to eq("on")
      expect(client.get_value("express-pay", "none")).to eq("on")
    end

    it "keep checking a renamed prerequisite config's newest definition after an update of another config" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(
          configs: [
            wire_config_requiring("new-checkout", "express-pay"),
            wire_config("new-checkout", "off"),
            wire_config("old-checkout", "off").merge("id" => "id-of-new-checkout")
          ]
        )
      )
      updates = updates_received_by(client)

      stream_request.send_event(delta_payload_text(configs: [wire_config("new-checkout", "on")]))
      updates.pop(timeout: 5)
      stream_request.send_event(delta_payload_text(configs: [wire_config("theme", "dark")]))
      updates.pop(timeout: 5)

      expect(client.get_value("express-pay", "none")).to eq("on")
    end

    it "keep serving the old key of a renamed config after an update that carries only its new key" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(
          configs: [
            wire_config("old-checkout", "on").merge("id" => "id-of-new-checkout")
          ]
        )
      )
      updates = updates_received_by(client)

      stream_request.send_event(delta_payload_text(configs: [wire_config("new-checkout", "on")]))
      updates.pop(timeout: 5)

      expect(client.get_value("new-checkout", "none")).to eq("on")
      expect(client.get_value("old-checkout", "none")).to eq("on")
    end

    it "stop meeting a prerequisite once its config's key belongs to a config with another ID" do
      client, stream_request = streaming_client_initialized_with(
        full_payload_text(
          configs: [
            wire_config_requiring("new-checkout", "express-pay"),
            wire_config("new-checkout", "on")
          ]
        )
      )
      updates = updates_received_by(client)

      stream_request.send_event(
        delta_payload_text(configs: [wire_config("new-checkout", "on").merge("id" => "id-of-another-config")])
      )
      updates.pop(timeout: 5)

      expect(client.get_value("new-checkout", "none")).to eq("on")
      expect(client.get_value("express-pay", "none")).to eq("not-met")
    end

    it "list every config that depends on an updated config through a chain, after it" do
      update = update_received_when(
        [wire_config_requiring("express-pay", "gift-wrap"), wire_config_requiring("new-checkout", "express-pay"),
         wire_config("new-checkout", "off"), wire_config("theme", "dark")],
        delta_payload_text(configs: [wire_config("new-checkout", "on")])
      )

      expect(update).to eq(update_with(keys: %w[new-checkout express-pay gift-wrap]))
    end

    it "list a config whose second prerequisite is the updated config" do
      express_pay = with_prerequisites(
        wire_config("express-pay", "on"), wire_prerequisite("theme", "is one of", "dark"),
        wire_prerequisite("new-checkout", "is one of", "on"), not_met_value: "not-met"
      )

      update = update_received_when(
        [express_pay, wire_config("new-checkout", "off"), wire_config("theme", "dark")],
        delta_payload_text(configs: [wire_config("new-checkout", "on")])
      )

      expect(update).to eq(update_with(keys: %w[new-checkout express-pay]))
    end

    it "list a config whose prerequisite config uses an updated segment" do
      new_checkout = wire_config(
        "new-checkout", "off", rules: [wire_rule_serving("on", conditions: [wire_segment_condition("beta-testers")])]
      )

      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), new_checkout, wire_config("theme", "dark")],
        delta_payload_text(segments: { "beta-testers" => wire_segment_of_contexts_with_trait("/beta", "yes") }),
        first_segments: { "beta-testers" => wire_segment_of_contexts_with_trait("/beta", "true") }
      )

      expect(update).to eq(update_with(keys: %w[new-checkout express-pay]))
    end

    it "list a config whose prerequisite config the client did not hold before" do
      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), wire_config("theme", "dark")],
        delta_payload_text(configs: [wire_config("new-checkout", "on")])
      )

      expect(update).to eq(update_with(keys: %w[new-checkout express-pay]))
    end

    it "list a config whose prerequisite config a full update leaves out" do
      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), wire_config("new-checkout", "on")],
        full_payload_text(configs: [wire_config_requiring("new-checkout", "express-pay")])
      )

      expect(update).to eq(update_with(keys: ["express-pay"], removed_keys: ["new-checkout"]))
    end

    it "list a config whose prerequisite config was dropped because its update cannot be read" do
      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), wire_config("new-checkout", "on")],
        delta_payload_text(configs: [wire_config("new-checkout", "on").merge("id" => nil)])
      )

      expect(update).to eq(update_with(keys: ["express-pay"], removed_keys: ["new-checkout"]))
    end

    it "list a config whose prerequisite config was replaced by one with another ID" do
      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), wire_config("new-checkout", "on")],
        delta_payload_text(configs: [wire_config("new-checkout", "on").merge("id" => "id-of-another-config")])
      )

      expect(update).to eq(update_with(keys: %w[new-checkout express-pay]))
    end

    it "list each of two configs that are each other's prerequisite once" do
      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), wire_config_requiring("express-pay", "new-checkout")],
        delta_payload_text(configs: [wire_config_requiring("express-pay", "new-checkout")])
      )

      expect(update).to eq(update_with(keys: %w[new-checkout express-pay]))
    end

    it "do not list the prerequisite config when only the config that depends on it is updated" do
      update = update_received_when(
        [wire_config_requiring("new-checkout", "express-pay"), wire_config("new-checkout", "on")],
        delta_payload_text(configs: [wire_config_requiring("new-checkout", "express-pay")])
      )

      expect(update).to eq(update_with(keys: ["express-pay"]))
    end
  end
end

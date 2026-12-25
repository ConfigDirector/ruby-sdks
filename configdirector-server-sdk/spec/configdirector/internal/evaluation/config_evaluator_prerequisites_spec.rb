# frozen_string_literal: true

RSpec.describe ConfigDirector::Internal::Evaluation::ConfigEvaluator do
  rollout_share = ConfigDirector::Internal::Evaluation::RolloutShare
  served_value = ConfigDirector::Internal::Evaluation::ServedValue
  new_checkout_id = "11111111-1111-4111-8111-111111111111"
  express_pay_id = "22222222-2222-4222-8222-222222222222"
  pricing_id = "33333333-3333-4333-8333-333333333333"

  context_of = lambda do |identifier, traits = {}|
    ConfigDirector::Internal::Evaluation::EvaluationContext.new(
      identifier: identifier, kind: nil, name: nil, traits: traits, app_name: nil, app_version: nil
    )
  end
  prerequisite = lambda do |config_id, operator, *target_values|
    ConfigDirector::Internal::Evaluation::Prerequisite.new(
      config_id: config_id, operator: operator, target_values: target_values
    )
  end
  trait_is = lambda do |trait, text|
    ConfigDirector::Internal::Evaluation::AttributeCondition.new(
      attribute: "traits", trait: trait, operator: "equals", target_type: "text", target_values: [text]
    )
  end
  value_rule = lambda do |value, condition|
    ConfigDirector::Internal::Evaluation::Rule.new(
      id: "rule", order: 0, type: "conditional", target: "value", value: value, value_id: "value-of-the-rule",
      variation_id: nil, conditions: [condition], shares: nil
    )
  end
  rollout = lambda do |percentage, value|
    share = ConfigDirector::Internal::Evaluation::Share.new(
      id: "share", percentage: percentage, value: value, value_id: nil, variation_id: nil
    )
    ConfigDirector::Internal::Evaluation::Rule.new(
      id: "rollout", order: 0, type: "percentage", target: "percentage", value: nil, value_id: nil,
      variation_id: nil, conditions: [], shares: [share]
    )
  end
  serving = lambda do |default_targeting_rule_value, prerequisites: [], rules: []|
    ConfigDirector::Internal::Evaluation::TargetingRules.new(
      default_value: default_targeting_rule_value, default_value_id: "value-default", default_variation_id: nil,
      rules: rules, prerequisites: prerequisites, not_met_value: "unavailable", not_met_value_id: "value-not-met",
      not_met_variation_id: "variation-not-met"
    )
  end
  evaluate = lambda do |config_id, context, targeting_rules_by_config_id, segments: {}|
    described_class.evaluate(
      config_id, targeting_rules_by_config_id.fetch(config_id), context, segments, targeting_rules_by_config_id
    )
  end
  express_pay = serving.call(
    "off", prerequisites: [prerequisite.call(new_checkout_id, "is one of", "true")],
           rules: [value_rule.call("on", trait_is.call("/plan", "team"))]
  )
  express_pay_rolled_out_to_everyone = serving.call(
    "off", prerequisites: [prerequisite.call(new_checkout_id, "is one of", "true")], rules: [rollout.call(100.0, "on")]
  )
  served_when_pricing_serves = lambda do |value_pricing_serves, prerequisite_on_pricing|
    evaluate.call(
      express_pay_id, context_of.call("ana"),
      { express_pay_id => serving.call("available", prerequisites: [prerequisite_on_pricing]),
        pricing_id => serving.call(value_pricing_serves) }
    ).value
  end
  served_when_new_checkout_and_pricing_serve = lambda do |new_checkout_value, pricing_value|
    prerequisites = [
      prerequisite.call(new_checkout_id, "is one of", "true"), prerequisite.call(pricing_id, "is one of", "pro")
    ]
    evaluate.call(
      express_pay_id, context_of.call("ana"),
      { express_pay_id => serving.call("available", prerequisites: prerequisites),
        new_checkout_id => serving.call(new_checkout_value), pricing_id => serving.call(pricing_value) }
    ).value
  end
  chain_of_configs = lambda do |length|
    dependent_configs = (1...length).to_h do |position|
      next_config = prerequisite.call("config-#{position + 1}", "is one of", "on")
      ["config-#{position}", serving.call("on", prerequisites: [next_config])]
    end
    dependent_configs.merge("config-#{length}" => serving.call("on"))
  end

  describe "for a config with a prerequisite" do
    it "serves the rule that matches when the prerequisite is met" do
      served = evaluate.call(
        express_pay_id, context_of.call("ana", { "plan" => "team" }),
        { express_pay_id => express_pay, new_checkout_id => serving.call("true") }
      )

      expect(served).to eq(
        served_value.new(
          value: "on", value_id: "value-of-the-rule", variation_id: nil, rollout_share: nil, served_by: :matching_rule
        )
      )
    end

    it "serves the default targeting rule value when the prerequisite is met and no rule matches" do
      served = evaluate.call(
        express_pay_id, context_of.call("ben", { "plan" => "free" }),
        { express_pay_id => express_pay, new_checkout_id => serving.call("true") }
      )

      expect(served).to eq(
        served_value.new(
          value: "off", value_id: "value-default", variation_id: nil, rollout_share: nil,
          served_by: :default_targeting_rule
        )
      )
    end

    it "serves the not-met value with its value ID and variation when the prerequisite is not met" do
      served = evaluate.call(
        express_pay_id, context_of.call("cleo", { "plan" => "team" }),
        { express_pay_id => express_pay, new_checkout_id => serving.call("false") }
      )

      expect(served).to eq(
        served_value.new(
          value: "unavailable", value_id: "value-not-met", variation_id: "variation-not-met", rollout_share: nil,
          served_by: :unmet_prerequisite
        )
      )
    end

    it "serves no share of the config's rollout when the prerequisite is not met" do
      served = evaluate.call(
        express_pay_id, context_of.call("cleo"),
        { express_pay_id => express_pay_rolled_out_to_everyone, new_checkout_id => serving.call("false") }
      )

      expect(served.served_by).to eq(:unmet_prerequisite)
      expect(served.rollout_share).to be_nil
    end

    it "serves the share of the config's rollout when the prerequisite is met" do
      served = evaluate.call(
        express_pay_id, context_of.call("ana"),
        { express_pay_id => express_pay_rolled_out_to_everyone, new_checkout_id => serving.call("true") }
      )

      expect(served.value).to eq("on")
      expect(served.rollout_share).to eq(rollout_share.new(rule_id: "rollout", share_id: "share"))
    end
  end

  describe "comparing the value a prerequisite config serves" do
    it "meets 'is one of' with the last value listed" do
      expect(served_when_pricing_serves.call("pro", prerequisite.call(pricing_id, "is one of", "basic", "pro")))
        .to eq("available")
    end

    it "meets 'is NOT one of' with a value outside the list" do
      expect(served_when_pricing_serves.call("team", prerequisite.call(pricing_id, "is NOT one of", "basic", "pro")))
        .to eq("available")
    end

    it "does not meet 'is NOT one of' with a listed value" do
      expect(served_when_pricing_serves.call("pro", prerequisite.call(pricing_id, "is NOT one of", "basic", "pro")))
        .to eq("unavailable")
    end

    it "matches the operator without regard to case" do
      expect(served_when_pricing_serves.call("pro", prerequisite.call(pricing_id, "IS ONE OF", "pro")))
        .to eq("available")
    end

    it "does not meet an operator it does not know" do
      expect(served_when_pricing_serves.call("pro", prerequisite.call(pricing_id, "starts with any of", "pro")))
        .to eq("unavailable")
    end

    it "does not meet 'is one of' with text that differs only in case" do
      expect(served_when_pricing_serves.call("pro", prerequisite.call(pricing_id, "is one of", "Pro")))
        .to eq("unavailable")
    end

    it "does not meet 'is one of' with a number written differently" do
      expect(served_when_pricing_serves.call("10", prerequisite.call(pricing_id, "is one of", "10.0")))
        .to eq("unavailable")
    end

    it "meets 'is NOT one of' with a config that serves no value" do
      expect(served_when_pricing_serves.call("", prerequisite.call(pricing_id, "is NOT one of", "pro")))
        .to eq("available")
    end
  end

  describe "for a prerequisite config that is not held" do
    it "does not meet 'is one of'" do
      dependent_config = serving.call("available", prerequisites: [prerequisite.call(pricing_id, "is one of", "pro")])

      served = evaluate.call(express_pay_id, context_of.call("ana"), { express_pay_id => dependent_config })

      expect(served.value).to eq("unavailable")
    end

    it "does not meet 'is NOT one of'" do
      dependent_config = serving.call(
        "available", prerequisites: [prerequisite.call(pricing_id, "is NOT one of", "pro")]
      )

      served = evaluate.call(express_pay_id, context_of.call("ana"), { express_pay_id => dependent_config })

      expect(served.value).to eq("unavailable")
    end
  end

  describe "for a config with two prerequisites" do
    it "runs the targeting rules when both are met" do
      expect(served_when_new_checkout_and_pricing_serve.call("true", "pro")).to eq("available")
    end

    it "serves the not-met value when only the first is not met" do
      expect(served_when_new_checkout_and_pricing_serve.call("false", "pro")).to eq("unavailable")
    end

    it "serves the not-met value when only the second is not met" do
      expect(served_when_new_checkout_and_pricing_serve.call("true", "basic")).to eq("unavailable")
    end
  end

  describe "evaluating a prerequisite config" do
    it "evaluates its rules for the same context with the segments given" do
      beta_testers = ConfigDirector::Internal::Evaluation::Segment.new(
        condition_groups: [[trait_is.call("/beta", "true")]]
      )
      in_beta_testers = ConfigDirector::Internal::Evaluation::SegmentCondition.new(operator: "in", segment_id: "beta")
      served = evaluate.call(
        express_pay_id, context_of.call("ana", { "beta" => "true", "plan" => "team" }),
        { express_pay_id => express_pay,
          new_checkout_id => serving.call("false", rules: [value_rule.call("true", in_beta_testers)]) },
        segments: { "beta" => beta_testers }
      )

      expect(served.value).to eq("on")
    end

    it "places a context inside a rollout that only the prerequisite config's own ID puts it in" do
      served = evaluate.call(
        express_pay_id, context_of.call("user-1"),
        { express_pay_id => express_pay,
          new_checkout_id => serving.call("false", rules: [rollout.call(50.0, "true")]) }
      )

      expect(served.value).to eq("off")
    end

    it "leaves a context outside a rollout that only the dependent config's ID would put it in" do
      served = evaluate.call(
        express_pay_id, context_of.call("ana"),
        { express_pay_id => express_pay,
          new_checkout_id => serving.call("false", rules: [rollout.call(50.0, "true")]) }
      )

      expect(served.value).to eq("unavailable")
    end

    it "compares its not-met value when its own prerequisite is not met" do
      served = evaluate.call(
        express_pay_id, context_of.call("ana"),
        { express_pay_id => serving.call(
          "available", prerequisites: [prerequisite.call(new_checkout_id, "is one of", "unavailable")]
        ),
          new_checkout_id => serving.call(
            "true", prerequisites: [prerequisite.call(pricing_id, "is one of", "pro")]
          ),
          pricing_id => serving.call("basic") }
      )

      expect(served.value).to eq("available")
    end

    it "does not count a rollout skipped inside it as a skipped rollout of the dependent config" do
      served = evaluate.call(
        express_pay_id, context_of.call(nil),
        { express_pay_id => express_pay,
          new_checkout_id => serving.call("true", rules: [rollout.call(100.0, "false")]) }
      )

      expect(served.value).to eq("off")
      expect(served.served_by).to eq(:default_targeting_rule)
    end
  end

  describe "for a chain of prerequisites" do
    it "evaluates the five configs of a chain of five" do
      served = evaluate.call("config-1", context_of.call("ana"), chain_of_configs.call(5))

      expect(served.value).to eq("on")
    end

    it "serves the not-met value for a chain of six" do
      served = evaluate.call("config-1", context_of.call("ana"), chain_of_configs.call(6))

      expect(served.served_by).to eq(:unmet_prerequisite)
    end

    it "counts the chain from the config that is evaluated" do
      served = evaluate.call("config-2", context_of.call("ana"), chain_of_configs.call(6))

      expect(served.value).to eq("on")
    end

    it "serves the not-met value of a config that is its own prerequisite" do
      own_prerequisite = serving.call(
        "available", prerequisites: [prerequisite.call(express_pay_id, "is one of", "available")]
      )

      served = evaluate.call(express_pay_id, context_of.call("ana"), { express_pay_id => own_prerequisite })

      expect(served.served_by).to eq(:unmet_prerequisite)
    end
  end
end

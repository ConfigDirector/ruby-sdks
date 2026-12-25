# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Connection
      module TargetingRulesParser
        def self.targeting_rules_defined_by(wire_target)
          Evaluation::TargetingRules.new(
            default_value: Evaluation::ScalarText.of(wire_target["defaultValue"]) || "",
            default_value_id: WireFields.text_or_nil_in(wire_target, "defaultValueId"),
            default_variation_id: WireFields.text_or_nil_in(wire_target, "defaultVariationId"),
            rules: rules_listed_in(wire_target), prerequisites: prerequisites_listed_in(wire_target),
            not_met_value: Evaluation::ScalarText.of(wire_target["prerequisitesNotMetValue"]) || "",
            not_met_value_id: WireFields.text_or_nil_in(wire_target, "prerequisitesNotMetValueId"),
            not_met_variation_id: WireFields.text_or_nil_in(wire_target, "prerequisitesNotMetVariationId")
          )
        end

        def self.rules_listed_in(wire_target)
          wire_rules = WireFields.objects_listed_in(wire_target, "rules", "the config", "a rule")

          wire_rules.map { |wire_rule| rule_defined_by(wire_rule) }
        end

        def self.prerequisites_listed_in(wire_target)
          wire_prerequisites = WireFields.objects_listed_in(
            wire_target, "prerequisites", "the config", "a prerequisite"
          )

          wire_prerequisites.map do |wire_prerequisite|
            Evaluation::Prerequisite.new(
              config_id: WireFields.text_required_in(wire_prerequisite, "configId", "a prerequisite"),
              operator: WireFields.text_required_in(wire_prerequisite, "operator", "a prerequisite"),
              target_values: WireFields.target_values_in(wire_prerequisite, "a prerequisite")
            )
          end
        end

        def self.rule_defined_by(wire_rule)
          rule_id = WireFields.text_required_in(wire_rule, "id", "a rule")
          Evaluation::Rule.new(
            id: rule_id, order: WireFields.whole_number_or_nil_in(wire_rule, "order"),
            type: WireFields.text_or_empty_in(wire_rule, "type"),
            target: WireFields.text_or_empty_in(wire_rule, "target"),
            value: Evaluation::ScalarText.of(wire_rule["value"]),
            value_id: WireFields.text_or_nil_in(wire_rule, "valueId"),
            variation_id: WireFields.text_or_nil_in(wire_rule, "variationId"),
            conditions: conditions_listed_in(wire_rule, rule_id), shares: shares_listed_in(wire_rule, rule_id)
          )
        end

        def self.conditions_listed_in(wire_rule, rule_id)
          wire_conditions = WireFields.objects_listed_in(wire_rule, "conditions", "rule #{rule_id}", "a condition")

          wire_conditions.map { |wire_condition| ConditionParser.condition_defined_by(wire_condition) }
        end

        def self.shares_listed_in(wire_rule, rule_id)
          return nil if wire_rule["percentages"].nil?

          WireFields.list_in(wire_rule, "percentages", "rule #{rule_id}").map do |wire_share|
            share_defined_by(wire_share)
          end
        end

        def self.share_defined_by(wire_share)
          percentage = finite_percentage_of(wire_share)

          Evaluation::Share.new(
            id: WireFields.text_required_in(wire_share, "id", "a rollout share"), percentage: percentage,
            value: Evaluation::ScalarText.of(wire_share["value"]),
            value_id: WireFields.text_or_nil_in(wire_share, "valueId"),
            variation_id: WireFields.text_or_nil_in(wire_share, "variationId")
          )
        end

        def self.finite_percentage_of(wire_share)
          percentage = wire_share.is_a?(Hash) ? wire_share["percentage"] : nil
          unless percentage.is_a?(Integer) || percentage.is_a?(Float)
            raise UnreadableDefinition, "a rollout share has no percentage"
          end

          percentage.clamp(-Float::MAX, Float::MAX).to_f
        end

        private_class_method :rules_listed_in, :prerequisites_listed_in, :rule_defined_by, :conditions_listed_in,
                             :shares_listed_in, :share_defined_by, :finite_percentage_of
      end
    end
  end
end

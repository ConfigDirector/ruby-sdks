# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Evaluation
      module ConfigEvaluator
        LONGEST_PREREQUISITE_CHAIN = 5
        FIRST_CHAIN_POSITION = 1

        private_constant :LONGEST_PREREQUISITE_CHAIN, :FIRST_CHAIN_POSITION

        def self.evaluate(config_id, targeting_rules, context, segments, targeting_rules_by_config_id,
                          chain_position: FIRST_CHAIN_POSITION)
          every_prerequisite_is_met = targeting_rules.prerequisites.all? do |prerequisite|
            prerequisite_met?(prerequisite, chain_position, context, segments, targeting_rules_by_config_id)
          end
          return targeting_rules.served_not_met_value unless every_prerequisite_is_met

          value_served_by_the_rules(config_id, targeting_rules, context, segments)
        end

        def self.prerequisite_met?(prerequisite, dependent_config_chain_position, context, segments,
                                   targeting_rules_by_config_id)
          return false if dependent_config_chain_position == LONGEST_PREREQUISITE_CHAIN

          targeting_rules = targeting_rules_by_config_id[prerequisite.config_id]
          return false if targeting_rules.nil?

          served = evaluate(
            prerequisite.config_id, targeting_rules, context, segments, targeting_rules_by_config_id,
            chain_position: dependent_config_chain_position + 1
          )

          prerequisite.met_by_served_value?(served.value)
        end

        def self.value_served_by_the_rules(config_id, targeting_rules, context, segments)
          a_rollout_was_skipped = false
          in_evaluation_order(targeting_rules.rules).each do |rule|
            served = rule.serve(config_id, context, segments)
            case served
            when ServedValue then return served
            when :rollout_skipped_no_identifier then a_rollout_was_skipped = true
            when :not_matched then nil
            end
          end

          targeting_rules.default_targeting_rule_value(a_rollout_was_skipped: a_rollout_was_skipped)
        end

        def self.in_evaluation_order(rules)
          rules.sort_by.with_index { |rule, position| [rule.order || Float::INFINITY, position] }
        end

        private_class_method :prerequisite_met?, :value_served_by_the_rules, :in_evaluation_order
      end
    end
  end
end

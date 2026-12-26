# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Client
      ServedConfigs = Data.define(:configs, :targeting_rules_by_config_id, :segments, :metadata)

      class ServedConfigs
        REASON_BY_SERVED_BY = {
          matching_rule: "found-match",
          default_targeting_rule: "found-match",
          default_targeting_rule_after_skipped_rollout: "rollout-skipped-no-identifier",
          unmet_prerequisite: "prerequisite-not-met"
        }.freeze

        private_constant :REASON_BY_SERVED_BY

        def self.without_definitions(metadata)
          new(configs: {}, targeting_rules_by_config_id: {}, segments: {}, metadata: metadata)
        end

        def after(payload)
          configs_held = payload.configs_held_after(configs)

          ServedConfigs.new(
            configs: configs_held,
            targeting_rules_by_config_id: newest_targeting_rules_by_config_id(configs_held, payload.configs),
            segments: payload.segments_held_after(segments), metadata: metadata
          )
        end

        def update_since(replaced_configs, payload)
          updated_keys = payload.configs.keys | keys_of_configs_using_any_segment_of(payload.segment_ids)
          updated_and_removed_config_ids = ids_of_updated_and_removed_configs(replaced_configs, updated_keys)

          ConfigsUpdatedEvent.new(
            keys: updated_keys + keys_of_configs_depending_on(updated_and_removed_config_ids, updated_keys),
            removed_keys: replaced_configs.configs.keys - configs.keys
          )
        end

        def evaluated_read(config_read)
          definition = configs[config_read.config_key]
          return config_read.evaluated_to_the_in_code_default_value("config-state-missing", nil) if definition.nil?

          evaluated_read_of(definition, config_read)
        end

        def states(context, config_keys)
          configs
            .select { |config_key, _definition| config_keys.nil? || config_keys.include?(config_key) }
            .transform_values { |definition| definition.state_serving(value_served_to(context, definition)) }
        end

        private

        def newest_targeting_rules_by_config_id(configs_held, configs_received)
          config_ids_held = configs_held.each_value.map(&:id)
          targeting_rules_received = configs_received.each_value.to_h do |definition|
            [definition.id, definition.targeting_rules]
          end

          targeting_rules_by_config_id.slice(*config_ids_held).merge(targeting_rules_received)
        end

        def keys_of_configs_using_any_segment_of(segment_ids)
          configs.select { |_config_key, definition| definition.uses_any_segment_of?(segment_ids) }.keys
        end

        def ids_of_updated_and_removed_configs(replaced_configs, updated_keys)
          unchanged_keys = configs.keys - updated_keys

          [configs, replaced_configs.configs].flat_map do |configs_by_key|
            configs_by_key.except(*unchanged_keys).each_value.map(&:id)
          end
        end

        def keys_of_configs_depending_on(config_ids, keys_already_listed)
          dependent_configs = configs.except(*keys_already_listed).select do |_config_key, definition|
            definition.depends_on_any_of?(config_ids)
          end
          return [] if dependent_configs.empty?

          dependent_configs.keys + keys_of_configs_depending_on(
            dependent_configs.each_value.map(&:id), keys_already_listed + dependent_configs.keys
          )
        end

        def evaluated_read_of(definition, config_read)
          served = value_served_to(config_read.context, definition)
          state = definition.state_serving(served)
          typed_value_or_reason = Value::ServedText.typed_as(
            config_read.in_code_default_value.kind, state.value, state.type
          )

          case typed_value_or_reason
          when Value::TypedValue
            config_read.evaluated_to(typed_value_or_reason, state, REASON_BY_SERVED_BY.fetch(served.served_by))
          else config_read.evaluated_to_the_in_code_default_value(typed_value_or_reason, state)
          end
        end

        def value_served_to(context, definition)
          Evaluation::ConfigEvaluator.evaluate(
            definition.id, definition.targeting_rules, evaluation_context_of(context), segments,
            targeting_rules_by_config_id
          )
        end

        def evaluation_context_of(context)
          Evaluation::EvaluationContext.new(
            identifier: context&.id, kind: context&.kind, name: context&.name, traits: context&.traits || {},
            app_name: metadata.app_name, app_version: metadata.app_version
          )
        end
      end
    end
  end
end

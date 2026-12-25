# frozen_string_literal: true

require_relative "wire_payloads"

module WirePrerequisites
  include WirePayloads

  def wire_prerequisite(config_key, operator, *target_values)
    { "configId" => "id-of-#{config_key}", "operator" => operator, "targetValues" => target_values }
  end

  def with_prerequisites(wire_config, *wire_prerequisites, not_met_value:, not_met_variation_id: nil)
    target = wire_config.fetch("target").merge(
      "prerequisites" => wire_prerequisites, "prerequisitesNotMetValue" => not_met_value,
      "prerequisitesNotMetValueId" => "not-met-value-id-of-#{wire_config.fetch("key")}",
      "prerequisitesNotMetVariationId" => not_met_variation_id
    )

    wire_config.merge("target" => target)
  end

  def wire_config_requiring(prerequisite_config_key, key)
    with_prerequisites(
      wire_config(key, "on"), wire_prerequisite(prerequisite_config_key, "is one of", "on"), not_met_value: "not-met"
    )
  end
end

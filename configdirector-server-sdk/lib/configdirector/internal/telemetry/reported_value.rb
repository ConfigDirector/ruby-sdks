# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      module ReportedValue
        MAXIMUM_CHARACTERS_REPORTED_AS_TEXT = 500
        BYTES_PER_UTF16_CODE_UNIT = 2
        JSON_CONFIG_TYPE = "json"

        private_constant :MAXIMUM_CHARACTERS_REPORTED_AS_TEXT, :BYTES_PER_UTF16_CODE_UNIT, :JSON_CONFIG_TYPE

        def self.reported_by_the_value_id_sent_with_it?(value, config_type, value_id_sent_with_the_value)
          return false if value_id_sent_with_the_value.nil?

          json_value?(value, config_type) || (value.is_a?(String) && !short_enough_to_report_as_text?(value))
        end

        def self.of(value, config_type)
          return { valueId: ValueId.of(CompactJsonText.of(value)) } if json_value?(value, config_type)

          text = ReportedText.of(Evaluation::ScalarText.of(value).to_s)

          short_enough_to_report_as_text?(text) ? { value: text } : { valueId: ValueId.of(text) }
        end

        def self.short_enough_to_report_as_text?(text)
          text.length <= MAXIMUM_CHARACTERS_REPORTED_AS_TEXT &&
            length_in_utf16_code_units_of(text) <= MAXIMUM_CHARACTERS_REPORTED_AS_TEXT
        end

        def self.length_in_utf16_code_units_of(text)
          return text.length unless text.valid_encoding?

          text.encode(Encoding::UTF_16LE).bytesize / BYTES_PER_UTF16_CODE_UNIT
        end

        def self.json_value?(value, config_type)
          config_type == JSON_CONFIG_TYPE || value.is_a?(Hash) || value.is_a?(Array)
        end

        private_class_method :short_enough_to_report_as_text?, :length_in_utf16_code_units_of, :json_value?
      end
    end
  end
end

# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      ReportedContext = Data.define(:kind, :identifier, :context)

      class ReportedContext
        KIND_OF_A_CONTEXT_WITHOUT_ONE = "user"
        IDENTIFIER_MAXIMUM_CHARACTERS = 256
        NAME_MAXIMUM_CHARACTERS = 256
        TRAITS_MAXIMUM_JSON_BYTES = 65_536

        private_constant :KIND_OF_A_CONTEXT_WITHOUT_ONE, :IDENTIFIER_MAXIMUM_CHARACTERS, :NAME_MAXIMUM_CHARACTERS,
                         :TRAITS_MAXIMUM_JSON_BYTES

        def self.of(context)
          return nil if context.nil? || context.anonymous?

          identifier = context.id
          return nil if identifier.nil? || identifier.empty?

          new(kind: context.kind || KIND_OF_A_CONTEXT_WITHOUT_ONE, identifier: identifier, context: context)
        end

        def wire_context
          { id: identifier, kind: kind, name: context.name, traits: context.traits }.compact
        end

        def first_size_limit_passed
          if more_characters_than?(IDENTIFIER_MAXIMUM_CHARACTERS, identifier) then "identifier-too-long"
          elsif more_characters_than?(NAME_MAXIMUM_CHARACTERS, context.name) then "name-too-long"
          elsif more_json_bytes_than?(TRAITS_MAXIMUM_JSON_BYTES, context.traits) then "traits-too-large"
          end
        end

        private

        def more_characters_than?(maximum_characters, text)
          !text.nil? && ReportedText.of(text).length > maximum_characters
        end

        def more_json_bytes_than?(maximum_bytes, traits)
          !traits.nil? && CompactJsonText.of(traits).bytesize > maximum_bytes
        rescue StandardError
          false
        end
      end
    end
  end
end

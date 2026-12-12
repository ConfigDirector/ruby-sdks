# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      BoundedTelemetryReport = Data.define(:outcome, :body, :evaluations_left_out, :captured_contexts_left_out)

      class BoundedTelemetryReport
        def self.of(body:, evaluations_left_out:, captured_contexts_left_out:)
          new(
            outcome: evaluations_left_out.zero? && captured_contexts_left_out.zero? ? :whole : :entries_left_out,
            body: body,
            evaluations_left_out: evaluations_left_out,
            captured_contexts_left_out: captured_contexts_left_out
          )
        end
      end
    end
  end
end

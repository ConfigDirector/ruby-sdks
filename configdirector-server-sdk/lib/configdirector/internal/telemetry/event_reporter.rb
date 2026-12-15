# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      class EventReporter
        LOG_BY_ANSWER_KIND = {
          accepted: ->(log, _answer) { log.debug { "Telemetry report successfully sent." } },
          failed_with_a_status: lambda do |log, answer|
            log.warn(
              "The telemetry endpoint responded with status #{answer.status}. " \
              "The events in this report were discarded."
            )
          end,
          unanswered: ->(log, answer) { log.warn("Error attempting to send telemetry data: #{answer.detail}") },
          rejected: ->(_log, _answer) {}
        }.freeze

        LOG_BY_BOUNDED_REPORT_OUTCOME = {
          whole: ->(_log, _bounded_report) {},
          entries_left_out: lambda do |log, bounded_report|
            log.warn(
              "The telemetry report reached the telemetry report size limit of " \
              "#{TelemetryReportSizeLimit::LIMIT_BYTES} bytes. #{bounded_report.evaluations_left_out} evaluations " \
              "and #{bounded_report.captured_contexts_left_out} captured contexts were not reported."
            )
          end
        }.freeze

        private_constant :LOG_BY_ANSWER_KIND, :LOG_BY_BOUNDED_REPORT_OUTCOME

        def initialize(endpoint, logger)
          @endpoint = endpoint
          @log = Logging::ClientLog.new(logger, component: "EventReporter")
        end

        def answer_to_delivering(report)
          bounded_report = @endpoint.bounded_report_of(report)
          LOG_BY_BOUNDED_REPORT_OUTCOME.fetch(bounded_report.outcome).call(@log, bounded_report)

          answer = @endpoint.answer_to(bounded_report)
          LOG_BY_ANSWER_KIND.fetch(answer.kind).call(@log, answer)

          answer
        end
      end
    end
  end
end

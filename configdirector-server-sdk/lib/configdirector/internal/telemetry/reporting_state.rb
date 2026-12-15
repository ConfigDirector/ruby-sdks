# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      class ReportingState
        COLLECTS_BY_REPORTING = {
          not_started: true,
          on_the_schedule: true,
          paused_after_a_rejected_report: false,
          closed: false
        }.freeze

        SCHEDULE_RUNS_BY_REPORTING = {
          not_started: false,
          on_the_schedule: true,
          paused_after_a_rejected_report: true,
          closed: false
        }.freeze

        TURN_ON_THE_SCHEDULE_BY_REPORTING = {
          not_started: :nothing_to_do,
          on_the_schedule: :report_what_was_collected,
          paused_after_a_rejected_report: :collect_again_after_the_pause,
          closed: :nothing_to_do
        }.freeze

        PAUSED_BY_REPORTING = {
          not_started: false,
          on_the_schedule: false,
          paused_after_a_rejected_report: true,
          closed: false
        }.freeze

        REPORTING_ONCE_STARTED_BY_REPORTING = {
          not_started: :on_the_schedule,
          on_the_schedule: :on_the_schedule,
          paused_after_a_rejected_report: :paused_after_a_rejected_report,
          closed: :closed
        }.freeze

        REPORTING_IN_A_FORKED_PROCESS_BY_REPORTING = {
          not_started: :not_started,
          on_the_schedule: :on_the_schedule,
          paused_after_a_rejected_report: :on_the_schedule,
          closed: :closed
        }.freeze

        private_constant :COLLECTS_BY_REPORTING, :SCHEDULE_RUNS_BY_REPORTING, :TURN_ON_THE_SCHEDULE_BY_REPORTING,
                         :PAUSED_BY_REPORTING, :REPORTING_ONCE_STARTED_BY_REPORTING,
                         :REPORTING_IN_A_FORKED_PROCESS_BY_REPORTING

        def initialize(timing:, collected_telemetry:, log:)
          @timing = timing
          @collected_telemetry = collected_telemetry
          @log = log
          @reporting = :not_started
          @rejected_reports_in_a_row = 0
          @pause_seconds = 0.0
        end

        def collects?
          COLLECTS_BY_REPORTING.fetch(@reporting)
        end

        def schedule_runs?
          SCHEDULE_RUNS_BY_REPORTING.fetch(@reporting)
        end

        def turn_on_the_schedule
          TURN_ON_THE_SCHEDULE_BY_REPORTING.fetch(@reporting)
        end

        def seconds_before_the_next_turn
          PAUSED_BY_REPORTING.fetch(@reporting) ? @pause_seconds : @timing.seconds_between_reports
        end

        def start
          @reporting = REPORTING_ONCE_STARTED_BY_REPORTING.fetch(@reporting)
        end

        def resume_in_a_forked_process
          @reporting = REPORTING_IN_A_FORKED_PROCESS_BY_REPORTING.fetch(@reporting)
        end

        def close
          @reporting = :closed
        end

        def collect_again_after_the_pause
          @reporting = :on_the_schedule
          @collected_telemetry.discard_everything_held
        end

        def take_in(answer)
          case answer.kind
          when :accepted then @rejected_reports_in_a_row = 0
          when :rejected then take_in_a_report_rejected_with(answer.status)
          when :failed_with_a_status, :unanswered then nil
          end
        end

        private

        def take_in_a_report_rejected_with(status)
          rejection_in_words = "A telemetry report was rejected with status #{status}."
          if schedule_runs? then pause_after_the_rejected_report(rejection_in_words)
          else @log.warn(rejection_in_words)
          end
        end

        def pause_after_the_rejected_report(rejection_in_words)
          @rejected_reports_in_a_row += 1
          @pause_seconds = Connection::RetryOfAFailedRequest.wait_seconds_after_rejections_in_a_row(
            @rejected_reports_in_a_row, @timing.random_fraction.call
          )
          @reporting = :paused_after_a_rejected_report
          @collected_telemetry.discard_everything_held
          @log.warn("#{rejection_in_words} Telemetry is paused for #{Connection::WaitInWords.of(@pause_seconds)}.")
        end
      end
    end
  end
end

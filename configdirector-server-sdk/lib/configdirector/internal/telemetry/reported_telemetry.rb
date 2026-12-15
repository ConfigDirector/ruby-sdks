# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      class ReportedTelemetry
        def self.for_a_client_with(
          server_sdk_key:, metadata:, connection_options:, telemetry_options:, sdk_identity:, logger:
        )
          reporting_to(
            url: connection_options.url, server_sdk_key: server_sdk_key, metadata: metadata,
            sdk_identity: sdk_identity, event_queue_limit: telemetry_options.event_queue_limit,
            timing: ReportTiming.of_a_client_reporting_every(telemetry_options.flush_interval), logger: logger
          )
        end

        def self.reporting_to(url:, server_sdk_key:, metadata:, sdk_identity:, event_queue_limit:, timing:, logger:)
          endpoint = TelemetryEndpoint.new(
            url: url, server_sdk_key: server_sdk_key, metadata: metadata, sdk_identity: sdk_identity,
            seconds_a_report_may_take: timing.seconds_a_report_may_take
          )

          new(
            reporter: EventReporter.new(endpoint, logger),
            collected_telemetry: CollectedTelemetry.new(event_queue_limit), schedule: ReportSchedule.new(timing),
            timing: timing, logger: logger
          )
        end

        def initialize(reporter:, collected_telemetry:, schedule:, timing:, logger:)
          @reporter = reporter
          @collected_telemetry = collected_telemetry
          @schedule = schedule
          @log = Logging::ClientLog.new(logger, component: "TelemetryEventCollector")
          @lock = Mutex.new
          @reporting = ReportingState.new(timing: timing, collected_telemetry: collected_telemetry, log: @log)
        end

        def record_evaluation(evaluated_read)
          @lock.synchronize do
            @collected_telemetry.add_evaluation(evaluated_read) if @reporting.collects?
          end
        end

        def record_tracked_event(admission)
          @lock.synchronize do
            @reporting.collects? ? @collected_telemetry.add_tracked_event(admission) : []
          end
        end

        def count_invalid_context(kind_sample)
          @lock.synchronize { @collected_telemetry.count_invalid_context(kind_sample) }
        end

        def start_reporting
          @lock.synchronize do
            @reporting.start
            start_the_schedule_when_it_runs
          end
        end

        def choose_the_reporter_of_what_the_parent_process_collected(forked_through)
          @collected_telemetry.choose_the_reporter_of_what_the_parent_process_collected(forked_through)
        end

        def restart_in_a_forked_process
          @lock.synchronize do
            @reporting.resume_in_a_forked_process
            start_the_schedule_when_it_runs
          end
        end

        def close
          last_report = @lock.synchronize do
            report = @reporting.collects? ? @collected_telemetry.taken_for_a_report : nil
            @reporting.close

            report
          end

          @schedule.stop
          @schedule.wait_for_a_report_being_sent
          send_to_the_endpoint(last_report) unless last_report.nil?
        end

        private

        def start_the_schedule_when_it_runs
          @schedule.start { take_the_turn_on_the_schedule } if @reporting.schedule_runs?
        end

        def take_the_turn_on_the_schedule
          report = @lock.synchronize { report_taken_at_this_turn }
          send_to_the_endpoint(report) unless report.nil?
          @lock.synchronize { @reporting.seconds_before_the_next_turn }
        end

        def report_taken_at_this_turn
          case @reporting.turn_on_the_schedule
          when :report_what_was_collected then return @collected_telemetry.taken_for_a_report
          when :collect_again_after_the_pause then @reporting.collect_again_after_the_pause
          when :nothing_to_do then nil
          end

          nil
        end

        def send_to_the_endpoint(report)
          return if report.empty?

          answer = @reporter.answer_to_delivering(report)
          @lock.synchronize { @reporting.take_in(answer) }
        rescue StandardError => e
          @log.warn("Error flushing telemetry events: #{e.class}: #{e.message.inspect}")
        end
      end
    end
  end
end

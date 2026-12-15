# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      class CollectedTelemetry
        SHARE_OF_THE_EVENT_QUEUE_FOR_EVALUATIONS = 0.7
        SHARE_OF_THE_EVENT_QUEUE_FOR_CAPTURED_CONTEXTS = 0.3

        REPORTER_OF_WHAT_THE_PARENT_PROCESS_COLLECTED_BY_WHAT_FORKED = {
          fork: :parent_process,
          daemon: :forked_process
        }.freeze

        private_constant :SHARE_OF_THE_EVENT_QUEUE_FOR_EVALUATIONS, :SHARE_OF_THE_EVENT_QUEUE_FOR_CAPTURED_CONTEXTS,
                         :REPORTER_OF_WHAT_THE_PARENT_PROCESS_COLLECTED_BY_WHAT_FORKED

        def initialize(event_queue_limit)
          @evaluations_limit = (event_queue_limit * SHARE_OF_THE_EVENT_QUEUE_FOR_EVALUATIONS).ceil
          @captured_contexts_limit = (event_queue_limit * SHARE_OF_THE_EVENT_QUEUE_FOR_CAPTURED_CONTEXTS).floor
          @invalid_context_submissions = InvalidContextSubmissions.new
          @size_limit_passed_by_context = ObjectSpace::WeakMap.new
          @tracked_event_queue = TrackedEventQueue.new
          @collecting_process_id = Process.pid
          discard_the_queued_events
        end

        def add_evaluation(evaluated_read)
          leave_to_the_parent_process_what_it_collected
          reported_context = ReportedContext.of(evaluated_read.evaluation.context)
          capture_or_count_over_a_size_limit(reported_context) unless reported_context.nil?
          @evaluations_collected_since ||= Time.now
          @evaluations << ReportedEvaluation.of(evaluated_read)
          return unless @evaluations.length > @evaluations_limit

          @evaluations.shift
          @evaluations_dropped += 1
        end

        def add_tracked_event(admission)
          leave_to_the_parent_process_what_it_collected
          @tracked_event_queue.add(admission)
        end

        def count_invalid_context(kind_sample)
          leave_to_the_parent_process_what_it_collected
          @invalid_context_submissions.count(kind_sample, Time.now)
        end

        def choose_the_reporter_of_what_the_parent_process_collected(forked_through)
          case REPORTER_OF_WHAT_THE_PARENT_PROCESS_COLLECTED_BY_WHAT_FORKED.fetch(forked_through)
          when :parent_process then nil
          when :forked_process then @collecting_process_id = Process.pid
          end
        end

        def taken_for_a_report
          leave_to_the_parent_process_what_it_collected
          taken_at = Time.now

          TelemetryReport.new(
            evaluations: @evaluations, evaluations_collected_since: @evaluations_collected_since,
            evaluations_dropped: @evaluations_dropped, captured_contexts: @captured_contexts.values,
            captured_contexts_dropped: @captured_contexts_dropped,
            invalid_context_wire_entries: @invalid_context_submissions.wire_entries_taken_for_a_report(taken_at),
            tracked_events: @tracked_event_queue.entries, taken_at: taken_at
          ).tap { discard_the_queued_events }
        end

        def discard_everything_held
          discard_the_queued_events
          @invalid_context_submissions.discard
        end

        private

        def discard_the_queued_events
          @evaluations = []
          @evaluations_collected_since = nil
          @evaluations_dropped = 0
          @captured_contexts = {}
          @captured_contexts_dropped = 0
          @tracked_event_queue.discard
        end

        def leave_to_the_parent_process_what_it_collected
          return if @collecting_process_id == Process.pid

          @collecting_process_id = Process.pid
          discard_everything_held
        end

        def capture_or_count_over_a_size_limit(reported_context)
          passed_size_limit = size_limit_passed_by(reported_context)
          if passed_size_limit.nil?
            capture(reported_context)
          else
            @invalid_context_submissions.count_over_a_size_limit(passed_size_limit, Time.now)
          end
        end

        def size_limit_passed_by(reported_context)
          context = reported_context.context
          return @size_limit_passed_by_context[context] if @size_limit_passed_by_context.key?(context)

          @size_limit_passed_by_context[context] = reported_context.first_size_limit_passed
        end

        def capture(reported_context)
          @captured_contexts[[reported_context.kind, reported_context.identifier]] = reported_context
          return unless @captured_contexts.size > @captured_contexts_limit

          @captured_contexts.shift
          @captured_contexts_dropped += 1
        end
      end
    end
  end
end

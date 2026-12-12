# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      class TelemetryReportSizeLimit
        LIMIT_BYTES = 10_485_760

        class FittingPrefix
          ENTRY_SEPARATOR_BYTES = ",".bytesize

          private_constant :ENTRY_SEPARATOR_BYTES

          attr_reader :entry_texts, :bytes

          def initialize
            @entry_texts = []
            @bytes = 0
          end

          def bytes_with(entry_text)
            bytes + (entry_texts.empty? ? 0 : ENTRY_SEPARATOR_BYTES) + entry_text.bytesize
          end

          def add(entry_text)
            @bytes = bytes_with(entry_text)
            @entry_texts << entry_text
          end
        end

        private_constant :FittingPrefix

        def self.bounded_report_of(wire_report)
          new(wire_report).bounded_report
        end

        private_class_method :new

        def initialize(wire_report)
          @wire_report = wire_report
          @evaluations = wire_report.fetch(:aggregatedEvents).fetch(:evaluatedConfig)
          @captured_contexts = wire_report.fetch(:discreteEvents).fetch(:capturedContexts)
          @evaluations_dropped_by_the_queue = wire_report.fetch(:droppedEvents).fetch(:evaluatedConfig)
          @captured_contexts_dropped_by_the_queue = wire_report.fetch(:droppedEvents).fetch(:capturedContexts)
          @bytes_around_the_counts = bytes_around_the_counts
        end

        def bounded_report
          evaluations_fitting = evaluations_fitting_without_captured_contexts
          evaluations_left_out = @evaluations.drop(evaluations_fitting.entry_texts.length).sum { |entry| entry[:count] }
          captured_contexts_fitting =
            evaluations_left_out.zero? ? captured_contexts_fitting_after(evaluations_fitting) : FittingPrefix.new

          bounded_report_holding(evaluations_fitting, evaluations_left_out, captured_contexts_fitting)
        end

        private

        def bytes_around_the_counts
          report_without_entries =
            report_holding([], [], evaluations_dropped_with(0), captured_contexts_dropped_with(0))

          CompactJsonText.of(report_without_entries).bytesize - digits_of(evaluations_dropped_with(0)) -
            digits_of(captured_contexts_dropped_with(0))
        end

        def evaluations_fitting_without_captured_contexts
          digits_with_every_captured_context_dropped =
            digits_of(captured_contexts_dropped_with(@captured_contexts.length))
          evaluation_counts = @evaluations.map { |entry| entry[:count] }

          longest_prefix_fitting(:aggregatedEvents, @evaluations, evaluation_counts) do |evaluations_left_out|
            @bytes_around_the_counts + digits_of(evaluations_dropped_with(evaluations_left_out)) +
              digits_with_every_captured_context_dropped
          end
        end

        def captured_contexts_fitting_after(evaluations_fitting)
          bytes_before_the_captured_contexts =
            @bytes_around_the_counts + digits_of(evaluations_dropped_with(0)) + evaluations_fitting.bytes
          one_context_each = Array.new(@captured_contexts.length, 1)

          longest_prefix_fitting(:discreteEvents, @captured_contexts, one_context_each) do |contexts_left_out|
            bytes_before_the_captured_contexts + digits_of(captured_contexts_dropped_with(contexts_left_out))
          end
        end

        def longest_prefix_fitting(report_member, entries, events_stood_for)
          prefix = FittingPrefix.new
          stood_for_by_the_rest = events_stood_for.sum
          containers_around_an_entry = [@wire_report, @wire_report.fetch(report_member), entries]
          entries.zip(events_stood_for).each do |entry, stood_for|
            stood_for_by_the_rest -= stood_for
            entry_text = CompactJsonText.of(entry, inside: containers_around_an_entry)
            break if yield(stood_for_by_the_rest) + prefix.bytes_with(entry_text) > LIMIT_BYTES

            prefix.add(entry_text)
          end
          prefix
        end

        def bounded_report_holding(evaluations_fitting, evaluations_left_out, captured_contexts_fitting)
          captured_contexts_left_out = @captured_contexts.length - captured_contexts_fitting.entry_texts.length

          BoundedTelemetryReport.of(
            body: body_holding(evaluations_fitting, evaluations_left_out, captured_contexts_fitting,
                               captured_contexts_left_out),
            evaluations_left_out: evaluations_left_out,
            captured_contexts_left_out: captured_contexts_left_out
          )
        end

        def body_holding(evaluations_fitting, evaluations_left_out, captured_contexts_fitting,
                         captured_contexts_left_out)
          CompactJsonText.of(
            report_holding(
              written_entries_of(evaluations_fitting), written_entries_of(captured_contexts_fitting),
              evaluations_dropped_with(evaluations_left_out), captured_contexts_dropped_with(captured_contexts_left_out)
            )
          )
        end

        def written_entries_of(prefix)
          prefix.entry_texts.map { |entry_text| WrittenJson.new(text: entry_text) }
        end

        def report_holding(evaluations, captured_contexts, evaluations_dropped, captured_contexts_dropped)
          @wire_report.merge(
            discreteEvents: @wire_report.fetch(:discreteEvents).merge(capturedContexts: captured_contexts),
            aggregatedEvents: @wire_report.fetch(:aggregatedEvents).merge(evaluatedConfig: evaluations),
            droppedEvents: { evaluatedConfig: evaluations_dropped, capturedContexts: captured_contexts_dropped }
          )
        end

        def evaluations_dropped_with(evaluations_left_out)
          AggregatedWireEntries.count_the_sdk_server_reads(@evaluations_dropped_by_the_queue + evaluations_left_out)
        end

        def captured_contexts_dropped_with(captured_contexts_left_out)
          AggregatedWireEntries.count_the_sdk_server_reads(
            @captured_contexts_dropped_by_the_queue + captured_contexts_left_out
          )
        end

        def digits_of(count)
          count.to_s.length
        end
      end
    end
  end
end

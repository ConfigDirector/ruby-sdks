# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Connection
      module WaitInWords
        SECONDS_PER_MINUTE = 60

        private_constant :SECONDS_PER_MINUTE

        def self.of(wait_seconds)
          whole_seconds = wait_seconds.round
          return count_in_words(whole_seconds, "second") if whole_seconds < SECONDS_PER_MINUTE

          count_in_words(wait_seconds.fdiv(SECONDS_PER_MINUTE).round, "minute")
        end

        def self.count_in_words(count, unit)
          count == 1 ? "#{count} #{unit}" : "#{count} #{unit}s"
        end

        private_class_method :count_in_words
      end
    end
  end
end

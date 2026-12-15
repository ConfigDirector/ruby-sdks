# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Connection
      module OpeningAtAnInit
        def self.of(opened_before:, rejections_in_a_row:)
          if !opened_before then :first_opening
          elsif rejections_in_a_row.any? then :opening_again_in_a_run_of_rejections
          else :left_open
          end
        end
      end
    end
  end
end

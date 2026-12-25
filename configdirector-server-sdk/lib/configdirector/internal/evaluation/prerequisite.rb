# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Evaluation
      Prerequisite = Data.define(:config_id, :operator, :target_values)

      class Prerequisite
        def met_by_served_value?(served_value)
          case operator.downcase
          when "is one of" then target_values.include?(served_value)
          when "is not one of" then !target_values.include?(served_value)
          else false
          end
        end
      end
    end
  end
end

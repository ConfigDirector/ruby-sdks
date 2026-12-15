# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Telemetry
      ReportAnswer = Data.define(:kind, :status, :detail)

      class ReportAnswer
        ACCEPTED_STATUSES = (200..299)
        REPORT_TOO_LARGE_STATUS = 413
        TOO_MANY_REQUESTS_STATUS = 429
        STATUSES_OF_A_REJECTED_REPORT = ((400..499).to_a - [REPORT_TOO_LARGE_STATUS, TOO_MANY_REQUESTS_STATUS]).freeze

        private_constant :ACCEPTED_STATUSES, :REPORT_TOO_LARGE_STATUS, :TOO_MANY_REQUESTS_STATUS,
                         :STATUSES_OF_A_REJECTED_REPORT

        def self.with_status(status)
          case status
          when ACCEPTED_STATUSES then new(kind: :accepted, status: status, detail: nil)
          when *STATUSES_OF_A_REJECTED_REPORT then new(kind: :rejected, status: status, detail: nil)
          else new(kind: :failed_with_a_status, status: status, detail: nil)
          end
        end

        def self.unanswered(detail)
          new(kind: :unanswered, status: nil, detail: detail)
        end
      end
    end
  end
end

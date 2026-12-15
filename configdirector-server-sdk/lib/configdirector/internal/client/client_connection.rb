# frozen_string_literal: true

module ConfigDirector
  module Internal
    module Client
      class ClientConnection
        WHAT_FOLLOWS_AN_INIT_WITHOUT_VALUES_BY_MODE = {
          "streaming" => "The client will continue to retry. " \
                         "Configs will return the in-code default value until the connection succeeds.",
          "polling" => "Since the client was configured without streaming, configs may not update and always " \
                       "return the in-code default value.",
          "offline" => "The offline values were not delivered, so configs return the in-code default value.",
          "test" => "Configs return the in-code default value until values arrive."
        }.freeze

        private_constant :WHAT_FOLLOWS_AN_INIT_WITHOUT_VALUES_BY_MODE

        def initialize(connection:, telemetry:, mode:, serving_state:, intake:, log:, lifecycle:)
          @connection = connection
          @telemetry = telemetry
          @mode = mode
          @lifecycle = lifecycle
          @connection_opened = false
          @serving_state = serving_state
          @log = log
          @report_rejection = ->(rejection) { intake.take_in_rejection(rejection) }
          @deliver_payload = ->(payload) { intake.take_in(payload) }
        end

        def open
          @telemetry.start_reporting
          @serving_state.expect_values_from_the_connection
          Process.singleton_class.prepend(RestartInForkedProcesses)
          case what_follows_a_fork(connection_opened: true)
          when :nothing_to_restart then nil
          when :restart_the_connection then LiveClientConnections::OF_THE_PROCESS.add(self)
          end
          @connection_opened = true

          @connection.open(report_rejection: @report_rejection, &@deliver_payload)
        end

        def close
          LiveClientConnections::OF_THE_PROCESS.remove(self)
          @connection.close
          @telemetry.close
        end

        def warn_that_no_values_arrived_within(timeout)
          @log.warn(
            "Timed out waiting for initialization after #{format("%g", timeout)}s. " \
            "#{WHAT_FOLLOWS_AN_INIT_WITHOUT_VALUES_BY_MODE.fetch(@mode)}"
          )
        end

        def choose_the_reporter_of_what_the_parent_process_collected(forked_through)
          @telemetry.choose_the_reporter_of_what_the_parent_process_collected(forked_through)
        end

        def restart_in_a_forked_process
          @lifecycle.synchronize do
            case what_follows_a_fork(connection_opened: @connection_opened)
            when :nothing_to_restart then nil
            when :restart_the_connection then restart_the_telemetry_and_the_connection
            end
          end
        rescue StandardError => e
          @log.error(
            "Failed to restart the connection in forked process #{Process.pid}: #{e.class}: #{e.message.inspect}"
          )
        end

        private

        def what_follows_a_fork(connection_opened:)
          WhatFollowsAFork.for_a_client_with(
            mode: @mode, connection_opened: connection_opened, closed: @serving_state.closed?
          )
        end

        def restart_the_telemetry
          @telemetry.restart_in_a_forked_process
        rescue StandardError => e
          @log.error("Failed to restart telemetry in forked process #{Process.pid}: #{e.class}: #{e.message.inspect}")
        end

        def restart_the_telemetry_and_the_connection
          restart_the_telemetry
          @log.debug { "Restarting the connection in forked process #{Process.pid}" }
          @serving_state.leave_the_delivery_of_the_first_values_to_the_parent_process
          @connection.restart_in_a_forked_process(report_rejection: @report_rejection, &@deliver_payload)
        end
      end
    end
  end
end

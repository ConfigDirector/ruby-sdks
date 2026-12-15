# frozen_string_literal: true

RSpec.describe ConfigDirector::Internal::Telemetry::ReportSchedule do
  let(:pauses_requested) { Queue.new }
  let(:schedule) do
    described_class.new(
      ConfigDirector::Internal::Telemetry::ReportTiming.new(
        seconds_before_the_first_report: 0.05, seconds_between_reports: 0.05, seconds_a_report_may_take: 1,
        random_fraction: -> { 0.5 },
        pause_before_the_next_turn: lambda do |seconds|
          pauses_requested << seconds
          sleep(seconds)
        end
      )
    )
  end

  after { schedule.stop }

  def telemetry_threads_alive
    Thread.list.count { |thread| thread.alive? && thread.name == "configdirector-telemetry" }
  end

  it "starts no second thread while its thread is alive" do
    schedule.start { 0.05 }

    schedule.start { 0.05 }

    expect(telemetry_threads_alive).to eq(1)
  end

  it "ends its thread when it is stopped" do
    schedule.start { 0.05 }

    schedule.stop
    schedule.wait_for_a_report_being_sent

    expect(telemetry_threads_alive).to eq(0)
  end

  it "ends its thread when it is stopped during a long pause" do
    schedule.start { 3600 }
    pauses_requested.pop(timeout: 2)
    pause_requested_by_the_turn = pauses_requested.pop(timeout: 2)

    schedule.stop
    schedule.wait_for_a_report_being_sent

    expect(pause_requested_by_the_turn).to eq(3600)
    expect(telemetry_threads_alive).to eq(0)
  end

  it "takes a turn after the wait before the first report, then after each pause the last turn asked for, until " \
     "it is stopped" do
    turns_taken = Queue.new
    pauses_asked_for = [0.1, 0.2]
    schedule.start do
      turns_taken << :turn
      pauses_asked_for.shift || 0.05
    end

    first_turn = turns_taken.pop(timeout: 2)
    second_turn = turns_taken.pop(timeout: 2)
    third_turn = turns_taken.pop(timeout: 2)
    schedule.stop
    schedule.wait_for_a_report_being_sent
    turns_taken.clear

    expect([first_turn, second_turn, third_turn]).to eq(%i[turn turn turn])
    expect(Array.new(3) { pauses_requested.pop(timeout: 0) }).to eq([0.05, 0.1, 0.2])
    expect(turns_taken.pop(timeout: 0.2)).to be_nil
  end
end

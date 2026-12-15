# frozen_string_literal: true

RSpec.describe ConfigDirector::Internal::Connection::RetryOfAFailedRequest do
  let(:random_fraction_of_the_shortest_wait) { 0.0 }
  let(:random_fraction_of_the_longest_wait) { 1 - Float::EPSILON }

  def rejection(rejections_in_a_row_before, random_fraction)
    described_class.after_a_failed_request(
      request_rejected: true, rejections_in_a_row_before: rejections_in_a_row_before,
      failed_attempts_in_a_row: rejections_in_a_row_before + 1, application_asked_for_the_request: false,
      random_fraction: random_fraction, seconds_the_server_asked_to_wait: nil
    )
  end

  def another_failure(failed_attempts_in_a_row, random_fraction, seconds_the_server_asked_to_wait: nil)
    described_class.after_a_failed_request(
      request_rejected: false, rejections_in_a_row_before: 0, failed_attempts_in_a_row: failed_attempts_in_a_row,
      application_asked_for_the_request: false, random_fraction: random_fraction,
      seconds_the_server_asked_to_wait: seconds_the_server_asked_to_wait
    )
  end

  def failed_poll(poll_rejected:, rejections_in_a_row_before:, random_fraction:, polling_interval_seconds: 30,
                  application_asked_for_the_poll: false, seconds_the_server_asked_to_wait: nil)
    described_class.after_a_failed_poll(
      poll_rejected: poll_rejected, rejections_in_a_row_before: rejections_in_a_row_before,
      application_asked_for_the_poll: application_asked_for_the_poll, random_fraction: random_fraction,
      polling_interval_seconds: polling_interval_seconds,
      seconds_the_server_asked_to_wait: seconds_the_server_asked_to_wait
    )
  end

  describe "the wait after a rejected request" do
    it "is at least 30 seconds after the first rejection" do
      expect(rejection(0, random_fraction_of_the_shortest_wait).wait_seconds).to eq(30)
    end

    it "is under 1 minute after the first rejection" do
      expect(rejection(0, random_fraction_of_the_longest_wait).wait_seconds).to eq(59.999)
    end

    it "is at least 1 minute after the second rejection in a row" do
      expect(rejection(1, random_fraction_of_the_shortest_wait).wait_seconds).to eq(60)
    end

    it "is under 2 minutes after the second rejection in a row" do
      expect(rejection(1, random_fraction_of_the_longest_wait).wait_seconds).to eq(119.999)
    end

    it "is at least 2 minutes after the third rejection in a row" do
      expect(rejection(2, random_fraction_of_the_shortest_wait).wait_seconds).to eq(120)
    end

    it "is under 4 minutes after the third rejection in a row" do
      expect(rejection(2, random_fraction_of_the_longest_wait).wait_seconds).to eq(239.999)
    end

    it "is at least 4 minutes after the fourth rejection in a row" do
      expect(rejection(3, random_fraction_of_the_shortest_wait).wait_seconds).to eq(240)
    end

    it "is under 8 minutes after the fourth rejection in a row" do
      expect(rejection(3, random_fraction_of_the_longest_wait).wait_seconds).to eq(479.999)
    end

    it "is at least 8 minutes after the fifth rejection in a row" do
      expect(rejection(4, random_fraction_of_the_shortest_wait).wait_seconds).to eq(480)
    end

    it "is under 16 minutes after the fifth rejection in a row" do
      expect(rejection(4, random_fraction_of_the_longest_wait).wait_seconds).to eq(959.999)
    end

    it "is at least 16 minutes after the sixth rejection in a row" do
      expect(rejection(5, random_fraction_of_the_shortest_wait).wait_seconds).to eq(960)
    end

    it "is under 32 minutes after the sixth rejection in a row" do
      expect(rejection(5, random_fraction_of_the_longest_wait).wait_seconds).to eq(1919.999)
    end

    it "is at least 30 minutes after the seventh rejection in a row" do
      expect(rejection(6, random_fraction_of_the_shortest_wait).wait_seconds).to eq(1800)
    end

    it "is under 60 minutes after the seventh rejection in a row" do
      expect(rejection(6, random_fraction_of_the_longest_wait).wait_seconds).to eq(3599.999)
    end

    it "is at least 30 minutes after the twentieth rejection in a row" do
      expect(rejection(19, random_fraction_of_the_shortest_wait).wait_seconds).to eq(1800)
    end

    it "is under 60 minutes after the twentieth rejection in a row" do
      expect(rejection(19, random_fraction_of_the_longest_wait).wait_seconds).to eq(3599.999)
    end

    it "counts the rejection in the run" do
      expect(rejection(3, random_fraction_of_the_shortest_wait).rejections_in_a_row).to eq(4)
    end
  end

  describe "how a rejected request is reported" do
    it "reports the first rejection of a run in full" do
      expect(rejection(0, random_fraction_of_the_shortest_wait).kind).to eq(:rejection_reported_in_full)
    end

    it "logs a later rejection of a run as a warning" do
      expect(rejection(1, random_fraction_of_the_shortest_wait).kind).to eq(:rejection_logged_as_a_warning)
    end

    it "reports a later rejection of a request the application asked for in full" do
      retry_of_the_request = described_class.after_a_failed_request(
        request_rejected: true, rejections_in_a_row_before: 2, failed_attempts_in_a_row: 1,
        application_asked_for_the_request: true, random_fraction: random_fraction_of_the_shortest_wait,
        seconds_the_server_asked_to_wait: nil
      )

      expect(retry_of_the_request.kind).to eq(:rejection_reported_in_full)
      expect(retry_of_the_request.rejections_in_a_row).to eq(3)
      expect(retry_of_the_request.wait_seconds).to eq(120)
    end
  end

  describe "the wait after another failure" do
    it "is at least 1 second after the first failed attempt" do
      expect(another_failure(1, random_fraction_of_the_shortest_wait).wait_seconds).to eq(1)
    end

    it "is under 2 seconds after the first failed attempt" do
      expect(another_failure(1, random_fraction_of_the_longest_wait).wait_seconds).to eq(1.999)
    end

    it "is at least 4 seconds after the third failed attempt in a row" do
      expect(another_failure(3, random_fraction_of_the_shortest_wait).wait_seconds).to eq(4)
    end

    it "is under 8 seconds after the third failed attempt in a row" do
      expect(another_failure(3, random_fraction_of_the_longest_wait).wait_seconds).to eq(7.999)
    end

    it "is at least 256 seconds after the ninth failed attempt in a row" do
      expect(another_failure(9, random_fraction_of_the_shortest_wait).wait_seconds).to eq(256)
    end

    it "is under 512 seconds after the ninth failed attempt in a row" do
      expect(another_failure(9, random_fraction_of_the_longest_wait).wait_seconds).to eq(511.999)
    end

    it "is at least 256 seconds after the thirtieth failed attempt in a row" do
      expect(another_failure(30, random_fraction_of_the_shortest_wait).wait_seconds).to eq(256)
    end

    it "is under 512 seconds after the thirtieth failed attempt in a row" do
      expect(another_failure(30, random_fraction_of_the_longest_wait).wait_seconds).to eq(511.999)
    end

    it "is the wait the SDK server asked for" do
      expect(another_failure(1, random_fraction_of_the_shortest_wait, seconds_the_server_asked_to_wait: 7)
        .wait_seconds).to eq(7)
    end

    it "is at least 1 second when the SDK server asked for a shorter wait" do
      expect(another_failure(1, random_fraction_of_the_shortest_wait, seconds_the_server_asked_to_wait: 0.2)
        .wait_seconds).to eq(1)
    end

    it "is at most 1 hour when the SDK server asked for a longer wait" do
      expect(another_failure(1, random_fraction_of_the_shortest_wait, seconds_the_server_asked_to_wait: 7200)
        .wait_seconds).to eq(3600)
    end

    it "is not a rejection" do
      expect(another_failure(1, random_fraction_of_the_shortest_wait).kind).to eq(:another_failure)
    end

    it "leaves the count of rejections in a row as it was" do
      retry_of_the_request = described_class.after_a_failed_request(
        request_rejected: false, rejections_in_a_row_before: 3, failed_attempts_in_a_row: 4,
        application_asked_for_the_request: false, random_fraction: random_fraction_of_the_shortest_wait,
        seconds_the_server_asked_to_wait: nil
      )

      expect(retry_of_the_request.rejections_in_a_row).to eq(3)
    end
  end

  describe "the wait after a failed poll" do
    it "waits out the rejection wait of the second rejected poll in a row when it is longer than the polling " \
       "interval" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 1, random_fraction: random_fraction_of_the_shortest_wait
      )

      expect(retry_of_the_poll.wait_seconds).to eq(60)
    end

    it "waits out the polling interval of a rejected poll when it is longer than the rejection wait" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 0, random_fraction: random_fraction_of_the_longest_wait,
        polling_interval_seconds: 300
      )

      expect(retry_of_the_poll.wait_seconds).to eq(300)
    end

    it "waits up to 60 minutes after the seventh rejected poll in a row" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 6, random_fraction: random_fraction_of_the_longest_wait,
        polling_interval_seconds: 300
      )

      expect(retry_of_the_poll.wait_seconds).to eq(3599.999)
    end

    it "adds a rejected poll to the rejections in a row" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 2, random_fraction: random_fraction_of_the_shortest_wait
      )

      expect(retry_of_the_poll.rejections_in_a_row).to eq(3)
    end

    it "reports the first rejected poll of a run in full" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 0, random_fraction: random_fraction_of_the_shortest_wait
      )

      expect(retry_of_the_poll.kind).to eq(:rejection_reported_in_full)
    end

    it "logs a later rejected poll of a run as a warning" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 1, random_fraction: random_fraction_of_the_shortest_wait
      )

      expect(retry_of_the_poll.kind).to eq(:rejection_logged_as_a_warning)
    end

    it "reports a later rejected poll the application asked for in full" do
      retry_of_the_poll = failed_poll(
        poll_rejected: true, rejections_in_a_row_before: 1, random_fraction: random_fraction_of_the_shortest_wait,
        application_asked_for_the_poll: true
      )

      expect(retry_of_the_poll.kind).to eq(:rejection_reported_in_full)
    end

    it "is another failure when the poll failed without being rejected" do
      retry_of_the_poll = failed_poll(
        poll_rejected: false, rejections_in_a_row_before: 0, random_fraction: random_fraction_of_the_shortest_wait
      )

      expect(retry_of_the_poll.kind).to eq(:another_failure)
    end

    it "leaves the rejections in a row as they were when the poll failed without being rejected" do
      retry_of_the_poll = failed_poll(
        poll_rejected: false, rejections_in_a_row_before: 3, random_fraction: random_fraction_of_the_shortest_wait
      )

      expect(retry_of_the_poll.rejections_in_a_row).to eq(3)
    end

    it "waits out the polling interval after a poll that failed without being rejected" do
      retry_of_the_poll = failed_poll(
        poll_rejected: false, rejections_in_a_row_before: 0, random_fraction: random_fraction_of_the_shortest_wait,
        polling_interval_seconds: 60
      )

      expect(retry_of_the_poll.wait_seconds).to eq(60)
    end

    it "waits out the wait the SDK server asked for when it is longer than the polling interval" do
      retry_of_the_poll = failed_poll(
        poll_rejected: false, rejections_in_a_row_before: 0, random_fraction: random_fraction_of_the_shortest_wait,
        polling_interval_seconds: 60, seconds_the_server_asked_to_wait: 90
      )

      expect(retry_of_the_poll.wait_seconds).to eq(90)
    end

    it "waits at most 1 hour for the SDK server after a poll that failed without being rejected" do
      retry_of_the_poll = failed_poll(
        poll_rejected: false, rejections_in_a_row_before: 0, random_fraction: random_fraction_of_the_shortest_wait,
        polling_interval_seconds: 60, seconds_the_server_asked_to_wait: 7200
      )

      expect(retry_of_the_poll.wait_seconds).to eq(3600)
    end
  end

  describe "#error_of_the_rejection" do
    it "names the rejection, its status and the wait before the next attempt" do
      error = rejection(0, random_fraction_of_the_shortest_wait).error_of_the_rejection(
        "Connection failed with status: 401", status: 401
      )

      expect(error).to be_a(ConfigDirector::ConfigDirectorConnectionError)
      expect(error.message).to eq("Connection failed with status: 401. The client will try again in 30 seconds.")
      expect(error.status).to eq(401)
    end
  end

  describe "#warning_of_the_rejection" do
    it "names the rejection again and the wait before the next attempt" do
      warning = rejection(1, random_fraction_of_the_longest_wait).warning_of_the_rejection(
        "Connection failed with status: 401"
      )

      expect(warning).to eq("Connection failed with status: 401 again. The client will try again in 2 minutes.")
    end
  end
end

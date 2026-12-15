# frozen_string_literal: true

RSpec.describe ConfigDirector::Internal::Connection::WaitInWords do
  it "names a wait under a minute in whole seconds" do
    expect(described_class.of(43.2)).to eq("43 seconds")
  end

  it "names a wait of one second in the singular" do
    expect(described_class.of(1)).to eq("1 second")
  end

  it "names a wait that rounds up to sixty seconds as a minute" do
    expect(described_class.of(59.999)).to eq("1 minute")
  end

  it "names a wait of a minute in the singular" do
    expect(described_class.of(60)).to eq("1 minute")
  end

  it "names a longer wait in whole minutes" do
    expect(described_class.of(2700)).to eq("45 minutes")
  end
end

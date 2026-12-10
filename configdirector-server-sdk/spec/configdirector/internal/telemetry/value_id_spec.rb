# frozen_string_literal: true

RSpec.describe ConfigDirector::Internal::Telemetry::ValueId do
  it "is the first 16 bytes of the SHA-384 digest of the text, in base62" do
    expect(described_class.of('{"greeting":"hi"}')).to eq("0YR7a6dHMOrfQMVZuTLhRh")
  end

  it "is the ID every SDK gives hello" do
    expect(described_class.of("hello")).to eq("2jbLiz7aDmQcrA8EuwSGIV")
  end

  it "is the ID every SDK gives world" do
    expect(described_class.of("world")).to eq("510G6Y2s0lTVeSansn7khQ")
  end

  it "is the ID every SDK gives a number written as text" do
    expect(described_class.of("42")).to eq("4MWzvhfJy9K7HJY1IKHSl4")
  end

  it "is the ID every SDK gives the empty text" do
    expect(described_class.of("")).to eq("1iyAr03mEvQQNyxDk93bYY")
  end

  it "is padded with zeros to 22 characters" do
    expect(described_class.of("padded-4")).to eq("0BPXaueZJKykzHQ4eLmubJ")
  end

  it "is the ID of the bytes of a text that is not ASCII" do
    expect(described_class.of('["é"]')).to eq("4qMaUKRCVNcizToyGtahXF")
  end
end

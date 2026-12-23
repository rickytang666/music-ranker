require "rails_helper"

RSpec.describe Matchup do
  let(:ranking) { create(:ranking) }
  let(:song_a) { create(:song) }
  let(:song_b) { create(:song) }

  def play(played_at, in_ranking: ranking)
    described_class.create!(ranking: in_ranking, song_a: song_a, song_b: song_b, winner: song_a, played_at: played_at)
  end

  it "keeps the newest matchups once past the cap" do
    start = Time.current
    ids = Array.new(described_class::QUEUE_CAP + 10) { |i| play(start + i.seconds).id }

    expect(ranking.matchups.ids).to match_array(ids.last(described_class::QUEUE_CAP))
  end

  it "keeps the latest matchup when timestamps tie" do
    now = Time.current
    ids = Array.new(described_class::QUEUE_CAP + 1) { play(now).id }

    expect(ranking.matchups.ids).to match_array(ids.last(described_class::QUEUE_CAP))
  end

  it "leaves other rankings alone" do
    other = play(1.year.ago, in_ranking: create(:ranking))
    (described_class::QUEUE_CAP + 1).times { |i| play(Time.current + i.seconds) }

    expect(described_class.exists?(other.id)).to be(true)
  end
end

require "rails_helper"

RSpec.describe EloService do
  let(:ranking) { create(:ranking) }

  def ranked(elo, count)
    create(:ranking_song, ranking: ranking, elo_score: elo, matchup_count: count, k_count: count)
  end

  def scores_after(winner, loser, confidence)
    described_class.call(winner, loser, confidence: confidence)
    [ winner.reload.elo_score, loser.reload.elo_score ]
  end

  describe "score changes" do
    it "leaves equal songs alone on a tie" do
      expect(scores_after(ranked(1000, 0), ranked(1000, 0), 0.5)).to eq([ 1000.0, 1000.0 ])
    end

    it "pulls unequal songs together on a tie, whichever is sent as the winner" do
      expect(scores_after(ranked(1400, 30), ranked(1000, 30), 0.5))
        .to match([ be_within(0.05).of(1388.3), be_within(0.05).of(1011.7) ])
      expect(scores_after(ranked(1000, 30), ranked(1400, 30), 0.5))
        .to match([ be_within(0.05).of(1011.7), be_within(0.05).of(1388.3) ])
    end

    it "moves two new songs by 100 on a full win" do
      expect(scores_after(ranked(1000, 0), ranked(1000, 0), 1.0)).to eq([ 1100.0, 900.0 ])
    end

    it "lowers a big favourite that only wins narrowly" do
      winner, loser = scores_after(ranked(1400, 10), ranked(1000, 10), 0.6)

      expect(winner).to be < 1400
      expect(loser).to be > 1000
    end

    it "never lowers the winner of a full win" do
      winner, loser = scores_after(ranked(2000, 10), ranked(1000, 10), 1.0)

      expect(winner).to be > 2000
      expect(loser).to be < 1000
    end

    it "settles repeated 60-40 picks at a gap of about 70" do
      winner = ranked(1000, 0)
      loser = ranked(1000, 0)
      100.times { described_class.call(winner, loser, confidence: 0.6) }

      expect(winner.elo_score - loser.elo_score).to be_within(1).of(70.4)
    end
  end

  describe "step size" do
    { 0 => 100, 5 => 50, 10 => 33.33, 30 => 14.29, 1000 => 8 }.each do |count, change|
      it "moves a song with #{count} matchups by #{change} on an even full win" do
        winner, = scores_after(ranked(1000, count), ranked(1000, 0), 1.0)

        expect(winner - 1000).to be_within(0.01).of(change)
      end
    end

    it "uses each song's own matchup count" do
      winner, loser = scores_after(ranked(1000, 0), ranked(1000, 30), 1.0)

      expect(winner - 1000).to be > (1000 - loser)
    end
  end

  it "counts the matchup for both songs, ties included" do
    winner = ranked(1000, 3)
    loser = ranked(1000, 7)
    scores_after(winner, loser, 0.5)

    expect([ winner.matchup_count, loser.matchup_count ]).to eq([ 4, 8 ])
  end
end

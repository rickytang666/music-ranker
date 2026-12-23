require 'rails_helper'

RSpec.describe MatchupSelectorService do
  def add_songs(ranking, count:, elo_start: 1000, elo_step: 50)
    count.times.map do |i|
      create(:ranking_song, ranking: ranking, elo_score: elo_start + (i * elo_step))
    end
  end

  let(:ranking) { create(:ranking) }

  def call(excluded_pairs: [])
    MatchupSelectorService.call(ranking, excluded_pairs: excluded_pairs)
  end

  context "with fewer than 2 songs" do
    it "returns nil with 0 songs" do
      expect(call).to be_nil
    end

    it "returns nil with 1 song" do
      create(:ranking_song, ranking: ranking)
      expect(call).to be_nil
    end
  end

  context "with 2 or more songs" do
    before { add_songs(ranking, count: 5) }

    it "returns a matchup with song_a and song_b" do
      expect(call).to include(:song_a, :song_b)
    end

    it "never matches a song against itself" do
      50.times do
        result = call
        expect(result[:song_a].id).not_to eq(result[:song_b].id)
      end
    end
  end

  context "excluded pairs" do
    it "never returns an excluded pair" do
      songs = add_songs(ranking, count: 3)
      a, b = songs[0].song_id, songs[1].song_id

      20.times do
        result = call(excluded_pairs: [ [ a, b ] ])
        ids = [ result[:song_a].id, result[:song_b].id ].sort
        expect(ids).not_to eq([ a, b ].sort)
      end
    end

    it "falls back when all pairs involving a song are excluded" do
      songs = add_songs(ranking, count: 3)
      excluded = songs[1..].map { |rs| [ songs[0].song_id, rs.song_id ] }
      expect(call(excluded_pairs: excluded)).not_to be_nil
    end

    it "does not repeat the latest pair when every pair is excluded" do
      ids = add_songs(ranking, count: 3).map(&:song_id)
      latest = ids.last(2)
      excluded = ids.combination(2).to_a - [ latest ] + [ latest ]

      30.times do
        result = call(excluded_pairs: excluded)
        expect([ result[:song_a].id, result[:song_b].id ]).not_to match_array(latest)
      end
    end
  end

  context "weighting" do
    around do |example|
      previous = srand(1)
      example.run
      srand(previous)
    end

    it "strongly prefers opponents with close scores" do
      base, near, far = [ 1000, 1050, 1200 ].map { |elo| create(:ranking_song, ranking: ranking, elo_score: elo) }
      opponents = Array.new(1500) { call }.select { |r| r[:song_a].id == base.song_id }.map { |r| r[:song_b].id }

      expect(opponents.count(near.song_id)).to be > 8 * opponents.count(far.song_id)
    end

    it "picks top songs first 1.5 times as often" do
      top_ids = add_songs(ranking, count: 30).last(20).map(&:song_id)
      from_top = Array.new(2000) { call }.count { |r| top_ids.include?(r[:song_a].id) }

      # 20 boosted songs against 10 unboosted: 30 / 40
      expect(from_top / 2000.0).to be_within(0.03).of(0.75)
    end

    [ 3, 5, 10, 30, 100, 300 ].each do |size|
      it "gives every song matchups in a list of #{size}" do
        add_songs(ranking, count: size, elo_start: 700, elo_step: 600.0 / size)
        (size * 3).times do
          pair = call
          ranking.ranking_songs.where(song_id: [ pair[:song_a].id, pair[:song_b].id ])
                 .update_all("matchup_count = matchup_count + 1")
        end

        expect(ranking.ranking_songs.minimum(:matchup_count)).to be >= 1
      end
    end
  end
end

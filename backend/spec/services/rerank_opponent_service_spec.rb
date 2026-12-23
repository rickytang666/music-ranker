require "rails_helper"

RSpec.describe RerankOpponentService do
  let(:ranking) { create(:ranking) }

  around do |example|
    previous = srand(1)
    example.run
    srand(previous)
  end

  def add_songs(count)
    Array.new(count) { |i| create(:ranking_song, ranking: ranking, elo_score: 1300 - (600.0 * i / count)) }
  end

  def opponent_id(song, excluded_ids: [])
    described_class.call(ranking, song.song_id, excluded_ids: excluded_ids)&.dig(:song_b)&.id
  end

  it "offers opponents both above and below" do
    songs = add_songs(9)
    ids = Array.new(60) { opponent_id(songs[4]) }

    expect(ids).to include(*songs[0..3].last(2).map(&:song_id)).and include(*songs[5..6].map(&:song_id))
  end

  it "prefers opponents with close scores" do
    song, near, far = [ 1000, 1050, 1200 ].map { |elo| create(:ranking_song, ranking: ranking, elo_score: elo) }
    ids = Array.new(400) { opponent_id(song) }

    expect(ids.count(near.song_id)).to be > 8 * ids.count(far.song_id)
  end

  it "raises when the song is not in the ranking" do
    add_songs(3)

    expect { described_class.call(ranking, create(:song).id) }.to raise_error(ActiveRecord::RecordNotFound)
  end

  [ 3, 5, 10, 30, 100, 300 ].each do |size|
    it "gives the top and bottom song distinct opponents in a list of #{size}" do
      songs = add_songs(size)

      [ songs.first, songs.last ].each do |song|
        used = []
        5.times { (id = opponent_id(song, excluded_ids: used)) && used << id }

        expect(used.uniq.size).to eq([ 5, size - 1 ].min)
        expect(used).not_to include(song.song_id)
      end
    end
  end

  it "moves a settled song that became the favourite from 90th to the top 15 in 5 picks" do
    # bell-shaped with a standard deviation near 120, which is how simulated lists look after 30 matchups per song
    settled = (1..100).to_h do |place|
      share = (place - 0.5) / 100
      [ create(:ranking_song, ranking: ranking).id, 1000 + 67 * Math.log((1 - share) / share) ]
    end
    taste = settled.transform_values { |elo| (elo - 1000) * 1.65 }
    loved = RankingSong.find(settled.keys[89])

    places = Array.new(12) do
      settled.each { |id, elo| RankingSong.where(id: id).update_all(elo_score: elo, matchup_count: 30, k_count: 30) }
      used = []
      5.times do |pick|
        used << opponent_id(loved, excluded_ids: used)
        rival = ranking.ranking_songs.find_by!(song_id: used.last)
        preference = 1 / (1 + 10**((taste[rival.id] - taste.values.max - 20) / 400.0))
        EloService.call(loved.reload, rival, confidence: preference, rerank_song_id: (loved.song_id if pick.zero?))
      end
      ranking.ranking_songs.where("elo_score > ?", loved.reload.elo_score).count + 1
    end

    expect(places.sum / places.size.to_f).to be <= 15
  end
end

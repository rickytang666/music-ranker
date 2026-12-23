require "rails_helper"

RSpec.describe "re-ranking a song", type: :request do
  let(:user) { create(:user) }
  let(:headers) { { "Authorization" => "Bearer #{JsonWebToken.encode(user_id: user.id)}" } }
  let(:ranking) { create(:ranking, user: user) }
  let!(:songs) { Array.new(3) { create(:ranking_song, ranking: ranking, matchup_count: 20, k_count: 20) } }

  def get_opponent(song_id, skip_ids = [])
    get "/api/v1/rankings/#{ranking.id}/matchups/rerank", params: { song_id: song_id, skip_ids: skip_ids.join(",") }, headers: headers
  end

  def pick(extra = {})
    ids = { winner_id: songs[0].song_id, song_a_id: songs[0].song_id, song_b_id: songs[1].song_id, confidence: 0.8 }
    post "/api/v1/rankings/#{ranking.id}/matchups", params: { matchup: ids.merge(extra) }, headers: headers, as: :json
  end

  it "returns an opponent without changing the song" do
    get_opponent(songs[0].song_id, [ songs[1].song_id ])

    expect(response.parsed_body.dig("song_b", "id")).to eq(songs[2].song_id)
    expect(songs[0].reload.k_count).to eq(20)
  end

  it "is unprocessable once every opponent was used" do
    get_opponent(songs[0].song_id, songs[1..].map(&:song_id))

    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "is not found for a song outside the ranking" do
    get_opponent(create(:song).id)

    expect(response).to have_http_status(:not_found)
  end

  it "resets only the re-ranked song's k_count on its first pick" do
    pick(rerank_song_id: songs[0].song_id)

    expect(songs[0].reload).to have_attributes(k_count: 1, matchup_count: 21, elo_score: be_within(0.01).of(1060))
    expect(songs[1].reload).to have_attributes(k_count: 21, matchup_count: 21, elo_score: be_within(0.01).of(988))
  end

  it "keeps climbing from the reset on later picks" do
    pick(rerank_song_id: songs[0].song_id)
    pick

    expect(songs[0].reload).to have_attributes(k_count: 2, matchup_count: 22)
  end

  it "resets the losing song too when it is the one being re-ranked" do
    pick(rerank_song_id: songs[1].song_id)

    expect(songs[1].reload).to have_attributes(k_count: 1, elo_score: be_within(0.01).of(940))
  end

  it "keeps both k_counts climbing on normal picks" do
    pick

    expect(songs.first(2).map { |rs| rs.reload.k_count }).to eq([ 21, 21 ])
  end

  it "clears k_count when the ranking is reset" do
    post "/api/v1/rankings/#{ranking.id}/reset", headers: headers

    expect(ranking.ranking_songs.pluck(:k_count).uniq).to eq([ 0 ])
  end
end

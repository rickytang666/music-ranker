require "rails_helper"

RSpec.describe "spotify album tracks", type: :request do
  let(:user) { create(:user, access_token: "token", token_expires_at: 1.hour.from_now) }
  let(:headers) { { "Authorization" => "Bearer #{JsonWebToken.encode(user_id: user.id)}" } }

  it "returns the songs and how many albums are missing" do
    song = create(:song, duration_ms: 200_000)
    allow_any_instance_of(SpotifyImporterService)
      .to receive(:import_albums).with(%w[a1 a2]).and_return({ songs: [song], missing_albums: 1 })

    get "/api/v1/spotify/albums/tracks", params: { ids: "a1,a2" }, headers: headers

    expect(response.parsed_body["songs"].map { |s| s.values_at("id", "spotify_track_id", "duration_ms") }).to eq([[song.id, song.spotify_track_id, 200_000]])
    expect(response.parsed_body["missing_albums"]).to eq(1)
  end

  it "rejects more than 20 albums" do
    get "/api/v1/spotify/albums/tracks", params: { ids: (1..21).to_a.join(",") }, headers: headers

    expect(response).to have_http_status(:bad_request)
  end
end

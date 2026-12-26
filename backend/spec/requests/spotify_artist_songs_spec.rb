require "rails_helper"

RSpec.describe "spotify artist songs", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, access_token: "token", token_expires_at: 1.month.from_now) }
  let(:headers) { { "Authorization" => "Bearer #{JsonWebToken.encode(user_id: user.id)}" } }
  let(:tracks) do
    [
      { id: 1, title: "Song", artist_name: "Artist", duration_ms: 200_000, credited: true },
      { id: 2, title: "Song - Live", artist_name: "Artist", duration_ms: 200_000, credited: true }
    ]
  end
  let(:albums) { [{ id: "a1", name: "Album", type: "album", release_date: "2020", image_url: "art", tracks: tracks }] }
  let(:missing) { 0 }
  let!(:fetches) { [] }

  before do
    allow_any_instance_of(SpotifyImporterService).to receive(:artist_catalog) do |_, id|
      fetches << id
      { albums: albums, missing_albums: missing }
    end
  end

  def load_artist
    get "/api/v1/spotify/artists/artist/tracks", headers: headers
    response.parsed_body
  end

  it "groups the songs by album, with a reason on the ones left out" do
    create(:song, id: 1, spotify_track_id: "s1")
    create(:song, id: 2, spotify_track_id: "s2")
    expect(load_artist).to eq(
      "missing_albums" => 0,
      "albums" => [{
        "id" => "a1", "name" => "Album", "image_url" => "art",
        "tracks" => [
          { "id" => 1, "spotify_track_id" => "s1", "duration_ms" => 200_000, "title" => "Song", "artist_name" => "Artist", "skip_reason" => nil },
          { "id" => 2, "spotify_track_id" => "s2", "duration_ms" => 200_000, "title" => "Song - Live", "artist_name" => "Artist", "skip_reason" => "live" }
        ]
      }]
    )
  end

  it "reuses the saved list for a week, then fetches again" do
    first = load_artist
    travel(6.days) { expect(load_artist).to eq(first) }
    expect(fetches.size).to eq(1)

    travel(8.days) { load_artist }
    expect(fetches.size).to eq(2)
  end

  it "deletes other artists' lists once they expire" do
    ArtistCatalog.create!(spotify_artist_id: "old", albums: [], fetched_at: 8.days.ago)
    load_artist
    expect(ArtistCatalog.pluck(:spotify_artist_id)).to eq(["artist"])
  end

  context "when an album is missing" do
    let(:missing) { 1 }

    it "says so and does not save the gap" do
      expect(load_artist["missing_albums"]).to eq(1)
      load_artist
      expect(fetches.size).to eq(2)
    end
  end
end

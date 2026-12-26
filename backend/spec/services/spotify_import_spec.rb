require "rails_helper"

RSpec.describe "spotify import" do
  let(:user) { create(:user, access_token: "token", token_expires_at: 1.hour.from_now) }
  let(:requests) { [] }

  def reply(status, body = {}, headers = {})
    res = Net::HTTPResponse::CODE_TO_OBJ[status.to_s].new("1.1", status.to_s, "")
    headers.each { |k, v| res[k] = v }
    allow(res).to receive(:body).and_return(body.to_json)
    res
  end

  def stub_spotify(&handler)
    allow_any_instance_of(Net::HTTP).to receive(:request) do |_, req|
      requests << req.path
      handler.call(URI(req.path), Rack::Utils.parse_query(URI(req.path).query))
    end
  end

  def track(id) = { "id" => id, "name" => "Song #{id}", "duration_ms" => 200_000, "artists" => [{ "id" => "artist", "name" => "Artist" }] }

  def album(id, tracks, next_page: nil)
    { "id" => id, "name" => "Album #{id}", "images" => [{ "url" => "art" }], "release_date" => "2020",
      "tracks" => { "items" => tracks, "next" => next_page } }
  end

  before do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with(/\ASPOTIFY_CLIENT/).and_return("test")
    allow_any_instance_of(SpotifyClient).to receive(:sleep)
  end

  it "reads every page of an artist's albums, at most 10 at a time" do
    ids = (1..23).map { |n| "a#{n}" }
    stub_spotify do |uri, query|
      if uri.path.end_with?("/albums") && query["ids"]
        next reply(200, { albums: query["ids"].split(",").map { |id| album(id, [track("t-#{id}")]) } })
      end
      next reply(400, { error: { message: "Invalid limit" } }) if query["limit"].to_i > 10

      offset = query["offset"].to_i
      reply(200, { items: ids[offset, 10].map { |id| { id: id } }, next: (offset + 10 < 23 ? "more" : nil) })
    end

    catalog = SpotifyImporterService.new(user).artist_catalog("artist")

    expect(catalog[:albums].map { |a| a[:id] }).to eq(ids)
    expect(catalog[:missing_albums]).to eq(0)
    expect(catalog[:albums].first[:tracks]).to eq(
      [{ id: Song.find_by!(spotify_track_id: "t-a1").id, title: "Song t-a1", artist_name: "Artist", duration_ms: 200_000, credited: true }]
    )
  end

  it "imports albums in batches of 20 and pages past 50 tracks" do
    stub_spotify do |uri, query|
      if uri.path.end_with?("/albums")
        ids = query["ids"].split(",")
        reply(200, { albums: ids.map { |id| id == "a1" ? album(id, (1..50).map { |n| track("long#{n}") }, next_page: "more") : album(id, [track("t-#{id}")]) } })
      else
        expect(query["offset"]).to eq("50")
        reply(200, { items: [track("long51")], next: nil })
      end
    end
    create(:song, spotify_track_id: "t-a2", title: "Already here")

    songs = SpotifyImporterService.new(user).import_albums((1..21).map { |n| "a#{n}" })[:songs]

    expect(songs.map(&:spotify_track_id)).to eq((1..51).map { |n| "long#{n}" } + (2..21).map { |n| "t-a#{n}" })
    expect(songs.find { |s| s.spotify_track_id == "t-a2" }.title).to eq("Already here")
    expect(songs.first).to have_attributes(album_name: "Album a1", album_art_url: "art", spotify_album_id: "a1", duration_ms: 200_000)
    expect(requests.size).to eq(3)
  end

  it "gives searched songs their length" do
    stub_spotify { reply(200, { tracks: { items: [track("t1")] } }) }

    songs = SpotifyImporterService.new(user).search_tracks("song")

    expect(songs.map { |s| [s.spotify_track_id, s.duration_ms] }).to eq([["t1", 200_000]])
  end

  it "counts albums spotify could not load" do
    stub_spotify { reply(200, { albums: [album("a1", [track("t1")]), nil] }) }

    result = SpotifyImporterService.new(user).import_albums(%w[a1 a2])

    expect(result[:songs].map(&:spotify_track_id)).to eq(["t1"])
    expect(result[:missing_albums]).to eq(1)
  end

  it "fails instead of silently leaving an album out" do
    stub_spotify { reply(400, { error: { message: "bad" } }) }

    expect { SpotifyImporterService.new(user).import_albums(["a1"]) }.to raise_error(/400/)
  end

  it "retries a brief outage and a short rate limit" do
    replies = [reply(503), reply(429, {}, "Retry-After" => "1"), reply(200, { id: "t" })]
    stub_spotify { replies.shift }

    expect(SpotifyClient.new(user).track("t")).to eq("id" => "t")
  end

  it "does not retry a long wait or a used-up quota" do
    [reply(429, {}, "Retry-After" => "60"), reply(429, { error: { reason: "QUOTA_EXCEEDED" } }, "Retry-After" => "1")].each do |res|
      requests.clear
      stub_spotify { res }

      expect { SpotifyClient.new(user).track("t") }.to raise_error(SpotifyClient::RateLimitError)
      expect(requests.size).to eq(1)
    end
  end

  it "words a long wait in hours" do
    stub_spotify { reply(429, {}, "Retry-After" => "80545") }

    expect { SpotifyClient.new(user).track("t") }.to raise_error(SpotifyClient::RateLimitError, /try again in 23 hours/)
  end

  it "never repeats a write" do
    stub_spotify { reply(503) }

    expect { SpotifyClient.new(user).add_tracks_to_playlist("p", ["uri"]) }.to raise_error(SpotifyClient::ServiceUnavailableError)
    expect(requests.size).to eq(1)
  end

  it "turns off the retries built into net/http" do
    allow_any_instance_of(Net::HTTP).to receive(:request) do |http, _|
      expect(http.max_retries).to eq(0)
      reply(200, { id: "t" })
    end

    SpotifyClient.new(user).track("t")
  end

  [Net::ReadTimeout, EOFError].each do |error|
    it "reports #{error} as spotify being unavailable" do
      stub_spotify { raise error }

      expect { SpotifyClient.new(user).track("t") }.to raise_error(SpotifyClient::ServiceUnavailableError)
    end

    it "reports #{error} while renewing the login as spotify being unavailable" do
      user.update!(token_expires_at: 1.hour.ago)
      stub_spotify { raise error }

      expect { SpotifyClient.new(user) }.to raise_error(SpotifyClient::ServiceUnavailableError)
    end
  end

  it "blames spotify for a failed login renewal only when spotify is down" do
    user.update!(token_expires_at: 1.hour.ago)

    stub_spotify { reply(503) }
    expect { SpotifyClient.new(user) }.to raise_error(SpotifyClient::ServiceUnavailableError)

    stub_spotify { reply(400) }
    expect { SpotifyClient.new(user) }.to raise_error(RuntimeError, /400/)
  end
end

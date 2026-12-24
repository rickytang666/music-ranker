class SpotifyImporterService
  ALBUM_BATCH = 20

  def initialize(user)
    @client = SpotifyClient.new(user)
  end

  def search_artists(query)
    data = @client.search(query, type: "artist", limit: 5)
    data.dig("artists", "items").map do |a|
      { id: a["id"], name: a["name"], image_url: a.dig("images", 0, "url") }
    end
  end

  def search_albums(query)
    data = @client.search(query, type: "album", limit: 10)
    data.dig("albums", "items").map do |a|
      {
        id: a["id"],
        name: a["name"],
        artist_name: a.dig("artists", 0, "name"),
        image_url: a.dig("images", 0, "url"),
        release_date: a["release_date"]
      }
    end
  end

  def search_tracks(query)
    data = @client.search(query, type: "track", limit: 10)
    tracks = data.dig("tracks", "items").map { |t| serialize_track(t) }
    upsert_songs(tracks)
  end

  def artist_albums(artist_id)
    fetch_all_albums(artist_id).map do |a|
      {
        id: a["id"],
        name: a["name"],
        artist_name: a.dig("artists", 0, "name"),
        image_url: a.dig("images", 0, "url"),
        release_date: a["release_date"]
      }
    end
  end

  def import_artist_tracks(artist_id)
    import_albums(fetch_all_albums(artist_id).map { |a| a["id"] })
  end

  def import_albums(album_ids)
    # spotify returns null for an album it can't load
    missing, albums = album_ids.uniq.each_slice(ALBUM_BATCH).flat_map { |ids| @client.albums(ids)["albums"] }.partition(&:nil?)
    songs = upsert_songs(albums.flat_map { |album| all_tracks(album).map { |t| serialize_track(t, album: album) } })
    { songs: songs, missing_albums: missing.size }
  end

  private

  def paginate_spotify(offset = 0, &fetch)
    items = []
    loop do
      data    = fetch.call(offset)
      fetched = data["items"]
      items  += fetched
      break if data["next"].nil? || fetched.empty?
      offset += fetched.length
    end
    items
  end

  def fetch_all_albums(artist_id)
    paginate_spotify { |offset| @client.artist_albums(artist_id, offset: offset) }
  end

  def all_tracks(album)
    first = album["tracks"]
    return first["items"] if first["next"].nil?

    first["items"] + paginate_spotify(first["items"].length) { |offset| @client.album_tracks(album["id"], offset: offset) }
  end

  # bulk, since a full discography is hundreds of rows
  def upsert_songs(tracks)
    return [] if tracks.empty?

    Song.insert_all(tracks.uniq { |t| t[:spotify_track_id] }, unique_by: :spotify_track_id)
    ids = tracks.map { |t| t[:spotify_track_id] }.uniq
    Song.where(spotify_track_id: ids).index_by(&:spotify_track_id).values_at(*ids)
  end

  def serialize_track(track, album: nil)
    album ||= track["album"]
    {
      spotify_track_id: track["id"],
      title: track["name"],
      artist_name: track.dig("artists", 0, "name"),
      album_name: album&.dig("name"),
      album_art_url: album&.dig("images", 0, "url"),
      release_date: album&.dig("release_date"),
      spotify_album_id: album&.dig("id")
    }
  end
end

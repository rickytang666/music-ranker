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
    import_songs(data.dig("tracks", "items"))
  end

  def artist_catalog(artist_id)
    albums, missing = fetch_albums(artist_album_ids(artist_id))
    tracks = albums.to_h { |album| [album["id"], all_tracks(album)] }
    songs = upsert_songs(albums.flat_map { |a| tracks[a["id"]].map { |t| serialize_track(t, album: a) } }).index_by(&:spotify_track_id)

    catalog = albums.map do |album|
      {
        id: album["id"],
        name: album["name"],
        type: album["album_type"],
        release_date: album["release_date"],
        image_url: album.dig("images", 0, "url"),
        tracks: tracks[album["id"]].map { |t| catalog_track(t, songs[t["id"]], artist_id) }
      }
    end
    { albums: catalog, missing_albums: missing }
  end

  def import_albums(album_ids)
    albums, missing = fetch_albums(album_ids)
    songs = import_songs(albums.flat_map { |album| all_tracks(album).map { |t| t.merge("album" => album) } })
    { songs: songs, missing_albums: missing }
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

  def artist_album_ids(artist_id)
    paginate_spotify { |offset| @client.artist_albums(artist_id, offset: offset) }.map { |a| a["id"] }
  end

  def fetch_albums(ids)
    # spotify returns null for an album it can't load
    missing, albums = ids.uniq.each_slice(ALBUM_BATCH).flat_map { |batch| @client.albums(batch)["albums"] }.partition(&:nil?)
    [albums, missing.size]
  end

  def catalog_track(track, song, artist_id)
    {
      id: song.id,
      title: track["name"],
      artist_name: song.artist_name,
      duration_ms: track["duration_ms"],
      credited: track["artists"].any? { |a| a["id"] == artist_id }
    }
  end

  def all_tracks(album)
    first = album["tracks"]
    return first["items"] if first["next"].nil?

    first["items"] + paginate_spotify(first["items"].length) { |offset| @client.album_tracks(album["id"], offset: offset) }
  end

  def import_songs(tracks)
    lengths = tracks.to_h { |t| [t["id"], t["duration_ms"]] }
    upsert_songs(tracks.map { |t| serialize_track(t) }).each { |song| song.duration_ms = lengths[song.spotify_track_id] }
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

class ArtistCatalog < ApplicationRecord
  # spotify's terms don't allow keeping its content indefinitely
  MAX_AGE = 7.days

  scope :expired, -> { where(fetched_at: ..MAX_AGE.ago) }

  # the block fetches from spotify: { albums:, missing_albums: }
  def self.load(artist_id)
    expired.delete_all
    saved = find_by(spotify_artist_id: artist_id)
    return { albums: saved.albums, missing_albums: 0 } if saved

    fresh = yield
    # a saved gap would stay for a week
    if fresh[:missing_albums].zero?
      upsert({ spotify_artist_id: artist_id, albums: fresh[:albums], fetched_at: Time.current }, unique_by: :spotify_artist_id)
    end
    fresh
  end
end

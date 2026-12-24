class CreateArtistCatalogs < ActiveRecord::Migration[8.1]
  def change
    create_table :artist_catalogs do |t|
      t.string :spotify_artist_id, null: false, index: { unique: true }
      t.jsonb :albums, null: false
      t.datetime :fetched_at, null: false
    end
  end
end

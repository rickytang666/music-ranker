class AddKCountToRankingSongs < ActiveRecord::Migration[8.1]
  def up
    add_column :ranking_songs, :k_count, :integer, default: 0, null: false
    # left at 0, every settled song would move as fast as a new one
    execute "UPDATE ranking_songs SET k_count = matchup_count"
  end

  def down
    remove_column :ranking_songs, :k_count
  end
end

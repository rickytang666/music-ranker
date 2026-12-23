class RerankOpponentService
  def self.call(ranking, song_id, excluded_ids: [])
    new(ranking, song_id, excluded_ids).call
  end

  def initialize(ranking, song_id, excluded_ids)
    @ranking      = ranking
    @song_id      = song_id
    @excluded_ids = excluded_ids
  end

  def call
    ranking_songs = @ranking.ranking_songs.includes(:song).to_a
    song_rs       = ranking_songs.find { |rs| rs.song_id == @song_id }
    raise ActiveRecord::RecordNotFound, "song not in ranking" unless song_rs

    pool = ranking_songs.reject { |rs| rs == song_rs || @excluded_ids.include?(rs.song_id) }
    # shortest exponential wait: a weighted sample that still works when every weight is close to zero
    opponent = pool.min_by { |rs| -Math.log(1 - rand) * Math.exp(gap(rs, song_rs) / MatchupSelectorService::PROXIMITY_WIDTH) }
    opponent && { song_a: song_rs.song, song_b: opponent.song }
  end

  private

  def gap(rs_a, rs_b)
    (rs_a.elo_score - rs_b.elo_score).abs
  end
end

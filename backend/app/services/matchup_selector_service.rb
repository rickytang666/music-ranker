class MatchupSelectorService
  PROXIMITY_WIDTH = 50.0
  TOP_BOOST = 1.5
  TOP_SIZE_CAP = 10

  def self.call(ranking, excluded_pairs: [])
    new(ranking, excluded_pairs).call
  end

  def initialize(ranking, excluded_pairs = [])
    @ranking        = ranking
    @excluded_pairs = excluded_pairs.map { |p| p.map(&:to_i).sort }
  end

  def call
    ranking_songs = @ranking.ranking_songs.includes(:song).to_a
    return nil if ranking_songs.size < 2

    counts    = pair_counts
    song_a_rs = weighted_sample(ranking_songs)

    candidates = ranking_songs.reject { |rs|
      rs == song_a_rs || excluded_pair?(song_a_rs.song_id, rs.song_id)
    }

    # small lists run out of fresh pairs, but the one just shown or skipped should still not repeat
    candidates = ranking_songs.reject { |rs|
      rs == song_a_rs || [ song_a_rs.song_id, rs.song_id ].sort == @excluded_pairs.last
    } if candidates.empty?
    candidates = ranking_songs.reject { |rs| rs == song_a_rs } if candidates.empty?
    return nil if candidates.empty?

    song_b_rs = weighted_sample_opponent(candidates, song_a_rs, counts)
    { song_a: song_a_rs.song, song_b: song_b_rs.song }
  end

  private

  def weighted_sample(ranking_songs)
    top = top_songs(ranking_songs)
    sample_by_weights(ranking_songs) do |rs|
      (top.include?(rs) ? TOP_BOOST : 1.0) / (rs.matchup_count + 1)
    end
  end

  # twice the size of the top people care about, so songs just outside it can still climb in
  def top_songs(ranking_songs)
    size = 2 * [ TOP_SIZE_CAP, ranking_songs.size / 3 ].min
    ranking_songs.max_by(size, &:elo_score).to_set
  end

  def weighted_sample_opponent(candidates, song_a_rs, counts)
    sample_by_weights(candidates) do |rs|
      pair_key    = [ song_a_rs.song_id, rs.song_id ].sort
      pair_w      = 1.0 / (counts[pair_key] + 1)
      elo_diff    = (rs.elo_score - song_a_rs.elo_score).abs
      proximity_w = Math.exp(-elo_diff / PROXIMITY_WIDTH)
      pair_w * proximity_w
    end
  end

  def sample_by_weights(items, &weight_fn)
    weights    = items.map(&weight_fn)
    total      = weights.sum
    r          = rand * total
    cumulative = 0.0
    items.each_with_index do |item, i|
      cumulative += weights[i]
      return item if cumulative >= r
    end
    items.last
  end

  def excluded_pair?(id_a, id_b)
    @excluded_pairs.include?([ id_a, id_b ].sort)
  end

  def pair_counts
    @ranking.matchups.pluck(:song_a_id, :song_b_id)
            .each_with_object(Hash.new(0)) { |(a, b), h| h[[ a, b ].sort] += 1 }
  end
end

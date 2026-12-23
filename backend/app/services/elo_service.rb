class EloService
  INITIAL_K = 200.0
  K_DECAY = 0.2
  MIN_K = 16.0

  def self.call(winner_rs, loser_rs, confidence: 1.0)
    new(winner_rs, loser_rs, confidence: confidence).call
  end

  def initialize(winner_rs, loser_rs, confidence: 1.0)
    @winner_rs = winner_rs
    @loser_rs  = loser_rs
    @confidence = confidence
  end

  # confidence is the score itself, so a win weaker than the ratings predict lowers the winner
  def call
    surprise = @confidence - expected(@winner_rs.elo_score, @loser_rs.elo_score)

    apply(@winner_rs, surprise)
    apply(@loser_rs, -surprise)
  end

  private

  def apply(ranking_song, surprise)
    ranking_song.update!(
      elo_score:     ranking_song.elo_score + k_factor(ranking_song) * surprise,
      matchup_count: ranking_song.matchup_count + 1
    )
  end

  def expected(rating_a, rating_b)
    1.0 / (1.0 + 10.0**((rating_b - rating_a) / 400.0))
  end

  def k_factor(ranking_song)
    [ MIN_K, INITIAL_K / (1 + K_DECAY * ranking_song.matchup_count) ].max
  end
end

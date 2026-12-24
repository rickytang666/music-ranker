require "rails_helper"

RSpec.describe "saving picks", type: :request do
  let(:user) { create(:user) }
  let(:headers) { { "Authorization" => "Bearer #{JsonWebToken.encode(user_id: user.id)}" } }
  let(:ranking) { create(:ranking, user: user) }
  let!(:songs) { Array.new(3) { create(:ranking_song, ranking: ranking, matchup_count: 5, k_count: 5) } }

  def request(session, path, body = {})
    session.post "/api/v1/rankings/#{ranking.id}/#{path}", params: body, headers: headers, as: :json
    session.response.status
  end

  def pick(winner, loser, session: self)
    ids = { winner_id: winner.song_id, song_a_id: winner.song_id, song_b_id: loser.song_id, confidence: 0.9 }
    request(session, "matchups", { matchup: ids })
  end

  it "saves no matchup when a score update fails" do
    allow(EloService).to receive(:call).and_raise("boom")

    expect { pick(songs[0], songs[1]) }.to raise_error("boom")
    expect(ranking.matchups.count).to eq(0)
  end

  describe "at the same moment" do
    # transactional tests share one connection between threads, which hides races
    self.use_transactional_tests = false

    after do
      [ Matchup, RankingSong ].each { |model| model.where(ranking_id: ranking.id).delete_all }
      Ranking.where(id: ranking.id).delete_all
      Song.where(id: songs.map(&:song_id)).delete_all
      User.where(id: user.id).delete_all
    end

    let(:pick_started) { Queue.new }

    # the pause sits after scores are read, so without the lock the requests always overlap
    before do
      headers
      pick_started
      allow(EloService).to receive(:call).and_wrap_original do |original, *args, **kwargs|
        pick_started << true
        sleep 0.3
        original.call(*args, **kwargs)
      end
    end

    def at_once(*actions)
      actions.map { |action|
        Thread.new { action.call(ActionDispatch::Integration::Session.new(Rails.application)) }
      }.map(&:value)
    end

    def scores
      songs.map { |rs| rs.reload.elo_score.round(6) }
    end

    it "counts both picks that share a song, as if played one after the other" do
      statuses = at_once(
        ->(s) { pick(songs[0], songs[1], session: s) },
        ->(s) { pick(songs[0], songs[2], session: s) }
      )
      together = scores
      counts = songs.map { |rs| [ rs.matchup_count, rs.k_count ] }

      in_turn = [ [ 1, 2 ], [ 2, 1 ] ].map do |order|
        songs.each { |rs| rs.update!(elo_score: 1000, matchup_count: 5, k_count: 5) }
        order.each { |i| pick(songs[0], songs[i]) }
        scores
      end

      expect(statuses).to eq([ 201, 201 ])
      expect(counts).to eq([ [ 7, 7 ], [ 6, 6 ], [ 6, 6 ] ])
      expect(in_turn).to include(together)
    end

    it "does not deadlock on the same pair with the winner swapped" do
      statuses = at_once(
        ->(s) { pick(songs[0], songs[1], session: s) },
        ->(s) { pick(songs[1], songs[0], session: s) }
      )

      expect(statuses).to eq([ 201, 201 ])
      expect(songs.first(2).map { |rs| rs.reload.k_count }).to eq([ 7, 7 ])
    end

    it "does not let a pick in progress undo a reset" do
      at_once(
        ->(s) { pick(songs[0], songs[1], session: s) },
        ->(s) { pick_started.pop(timeout: 5); request(s, "reset") }
      )

      expect(scores).to eq([ 1000.0, 1000.0, 1000.0 ])
      expect(ranking.matchups.count).to eq(0)
    end

    def delete_during_pick(path)
      at_once(
        ->(s) { pick(songs[0], songs[1], session: s) },
        ->(s) { pick_started.pop(timeout: 5); s.delete(path, headers: headers); s.response.status }
      )
    end

    it "does not deadlock when the ranking is deleted" do
      expect(delete_during_pick("/api/v1/rankings/#{ranking.id}")).to eq([ 201, 204 ])
      expect(Ranking.exists?(ranking.id)).to be(false)
    end

    it "returns not found when songs are added while the ranking is being deleted" do
      songs[2].destroy
      deleting = Queue.new

      _, status = at_once(
        ->(_) { ranking.with_lock { deleting << true; sleep 0.3; ranking.destroy } },
        ->(s) { deleting.pop(timeout: 5); request(s, "songs", { song_ids: [ songs[2].song_id ] }) }
      )

      expect(status).to eq(404)
    end

    it "leaves no matchup behind when one of its songs is removed" do
      expect(delete_during_pick("/api/v1/rankings/#{ranking.id}/songs/#{songs[1].song_id}")).to eq([ 201, 204 ])
      expect(ranking.matchups.count).to eq(0)
    end
  end
end

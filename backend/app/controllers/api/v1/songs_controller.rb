module Api
  module V1
    class SongsController < BaseController
      before_action :set_ranking

      def index
        songs = @ranking.ranking_songs.ranked_order.map do |rs|
          rs.song.as_json(only: Song::JSON_FIELDS + [:spotify_album_id])
                 .merge(elo_score: rs.elo_score, matchup_count: rs.matchup_count)
        end
        render json: songs
      end

      def create
        song_ids = params.require(:song_ids)
        songs = Song.where(id: song_ids)

        # same lock as deleting the ranking, so songs added during a delete get a 404
        added = @ranking.with_lock do
          songs.map { |song| RankingSong.find_or_create_by(ranking: @ranking, song: song) }
        end

        render json: { added: added.count }, status: :created
      end

      def destroy
        # same lock as saving a pick, or one in progress could leave a matchup for the removed song
        @ranking.with_lock do
          @ranking.ranking_songs.find_by!(song_id: params[:id]).destroy
        end
        head :no_content
      end

      private

      def set_ranking
        @ranking = current_user.rankings.find(params[:ranking_id])
      end
    end
  end
end

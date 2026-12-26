module Api
  module V1
    class SpotifyController < BaseController
      rescue_from SpotifyClient::RateLimitError, with: :rate_limited
      rescue_from SpotifyClient::ForbiddenError, with: :forbidden
      rescue_from SpotifyClient::NotFoundError, with: :not_found
      rescue_from SpotifyClient::ServiceUnavailableError, with: :unavailable

      def search_artists
        results = importer.search_artists(params.require(:q))
        render json: results
      end

      def search_albums
        results = importer.search_albums(params.require(:q))
        render json: results
      end

      def search_tracks
        songs = importer.search_tracks(params.require(:q))
        render json: songs.map { |s| s.as_json(only: Song::JSON_FIELDS, methods: :duration_ms) }
      end

      def artist_tracks
        catalog = ArtistCatalog.load(params[:id]) { importer.artist_catalog(params[:id]) }
        albums = SongPickerService.call(catalog[:albums])
        render json: { albums: with_spotify_ids(albums), missing_albums: catalog[:missing_albums] }
      end

      def album_tracks
        ids = params.require(:ids).split(",")
        limit = SpotifyImporterService::ALBUM_BATCH
        return render json: { error: "at most #{limit} albums at a time" }, status: :bad_request if ids.size > limit

        result = importer.import_albums(ids)
        songs = result[:songs].map { |s| s.as_json(only: Song::JSON_FIELDS, methods: :duration_ms) }
        render json: { songs: songs, missing_albums: result[:missing_albums] }
      end

      private

      def importer
        @importer ||= SpotifyImporterService.new(current_user)
      end

      def with_spotify_ids(albums)
        spotify_ids = Song.where(id: albums.flat_map { |a| a[:tracks].pluck(:id) }).pluck(:id, :spotify_track_id).to_h
        albums.map do |album|
          album.merge(tracks: album[:tracks].map { |t| t.merge(spotify_track_id: spotify_ids[t[:id]]) })
        end
      end

      # handlers below forward err.message verbatim: SpotifyClient never puts a raw response body in one
      def rate_limited(err)
        render json: { error: err.message }, status: :too_many_requests
      end

      def forbidden(err)
        render json: { error: err.message }, status: :forbidden
      end

      def not_found(err)
        render json: { error: err.message }, status: :not_found
      end

      def unavailable(err)
        render json: { error: err.message }, status: :service_unavailable
      end
    end
  end
end

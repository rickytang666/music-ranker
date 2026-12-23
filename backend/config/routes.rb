Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "health" => "rails/health#show"

  namespace :internal do
    post "sync/rankings", to: "sync#rankings"
  end

  get "/auth/spotify/callback", to: "auth#callback"
  get "/auth/failure", to: "auth#failure"

  namespace :api do
    namespace :v1 do
      get "auth/me", to: "auth#me"
      delete "auth/logout", to: "auth#logout"

      scope "/spotify" do
        get "search/artists",     to: "spotify#search_artists"
        get "search/albums",      to: "spotify#search_albums"
        get "search/tracks",      to: "spotify#search_tracks"
        get "artists/:id/albums", to: "spotify#artist_albums"
        get "artists/:id/tracks", to: "spotify#artist_tracks"
        get "albums/:id/tracks",  to: "spotify#album_tracks"
      end

      resources :rankings, only: [:index, :create, :update, :destroy] do
          member { post :reset }
        resources :songs, only: [:index, :create, :destroy]
        resources :matchups, only: [:create] do
          collection do
            get :next
            get :challenge
            get :rerank
          end
        end
        resource :export, only: [:show] do
          collection { post :spotify }
        end
      end
    end
  end
end

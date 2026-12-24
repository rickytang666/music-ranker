class SpotifyClient
  BASE_URL = "https://api.spotify.com/v1"

  MAX_RETRIES = 2
  # a longer wait would hold the request open, so it goes back to the user instead
  MAX_RETRY_WAIT = 3

  NETWORK_ERRORS = [
    Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, EOFError, SocketError, SystemCallError, OpenSSL::SSL::SSLError
  ].freeze

  class RateLimitError < StandardError
    attr_reader :retry_after

    def initialize(message = nil, retry_after: nil)
      super(message)
      @retry_after = retry_after
    end
  end
  class ForbiddenError < StandardError; end
  class NotFoundError < StandardError; end
  class ServiceUnavailableError < StandardError; end

  def initialize(user)
    SpotifyTokenRefreshService.call(user)
    user.reload
    @token = user.access_token
  end

  def search(query, type:, limit: 10)
    get("/search", { q: query, type: type, limit: limit })
  end

  def artist_albums(artist_id, offset: 0)
    # spotify rejects anything over 10 here
    get("/artists/#{artist_id}/albums", { offset: offset, limit: 10, include_groups: "album,single" })
  end

  # up to 20 ids, each album comes with its first 50 tracks
  def albums(ids)
    get("/albums", { ids: ids.join(",") })
  end

  def album_tracks(album_id, offset: 0)
    get("/albums/#{album_id}/tracks", { offset: offset, limit: 50 })
  end

  def track(id)
    get("/tracks/#{id}")
  end

  def create_playlist(name, public: false)
    post("/me/playlists", { name: name, public: public, description: "exported from music ranker" })
  end

  def replace_playlist_tracks(playlist_id, uris)
    put("/playlists/#{playlist_id}/items", { uris: uris })
  end

  def add_tracks_to_playlist(playlist_id, uris)
    post("/playlists/#{playlist_id}/items", { uris: uris })
  end

  def update_playlist(playlist_id, name:)
    put("/playlists/#{playlist_id}", { name: name })
  end

  private

  def check_response!(res)
    case res.code
    when "429" then raise rate_limit_error(res)
    when "403" then raise ForbiddenError, "spotify api error 403: #{error_detail(res)}"
    when "404" then raise NotFoundError, "spotify api error 404: #{error_detail(res)}"
    when "500", "502", "503", "504" then raise ServiceUnavailableError, "spotify api error #{res.code}: #{error_detail(res)}"
    end
    raise "spotify api error #{res.code}: #{error_detail(res)}" unless res.is_a?(Net::HTTPSuccess) || res.is_a?(Net::HTTPNoContent)
  end

  def rate_limit_error(res)
    seconds = res["Retry-After"]&.to_i
    # a used-up quota also answers 429, and retrying it only makes the wait longer
    retry_after = seconds unless res.body.to_s.include?("QUOTA_EXCEEDED")
    RateLimitError.new("spotify rate limit, try again in #{wait_text(seconds)}", retry_after: retry_after)
  end

  # a used-up quota can mean most of a day
  def wait_text(seconds)
    return "a moment" if seconds.nil?
    return "#{seconds}s" if seconds < 120

    seconds < 7200 ? "#{(seconds / 60.0).ceil} minutes" : "#{(seconds / 3600.0).ceil} hours"
  end

  # message field only, these strings reach the client too
  def error_detail(res)
    JSON.parse(res.body.to_s).dig("error", "message").presence || "no message"
  rescue JSON::ParserError, TypeError
    "unparseable body (#{res.body.to_s.bytesize} bytes)"
  end

  def build_http(uri)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 10
    # net/http repeats timed out requests by default, on top of with_retries
    http.max_retries = 0
    http
  end

  def post(path, body = {})
    request(Net::HTTP::Post, path, body)
  end

  def put(path, body = {})
    request(Net::HTTP::Put, path, body)
  end

  def get(path, params = {})
    uri = URI("#{BASE_URL}#{path}")
    if params.any?
      uri.query = params.map { |k, v|
        "#{k}=#{URI.encode_www_form_component(v.to_s).gsub('%2C', ',')}"
      }.join("&")
    end

    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@token}"

    with_retries { JSON.parse(perform(uri, req).body) }
  end

  # reads only: repeating a write could add the same tracks twice
  def with_retries
    attempts = 0
    begin
      yield
    rescue RateLimitError, ServiceUnavailableError => e
      attempts += 1
      wait = e.is_a?(RateLimitError) ? e.retry_after : attempts * 0.5
      raise if attempts > MAX_RETRIES || wait.nil? || wait > MAX_RETRY_WAIT

      sleep wait
      retry
    end
  end

  def perform(uri, req)
    res = build_http(uri).request(req)
    check_response!(res)
    res
  rescue *NETWORK_ERRORS => e
    raise ServiceUnavailableError, "could not reach spotify: #{e.class}"
  end

  def request(klass, path, body = {})
    uri = URI("#{BASE_URL}#{path}")
    req = klass.new(uri)
    req["Authorization"] = "Bearer #{@token}"
    req["Content-Type"] = "application/json"
    req.body = body.to_json

    res = perform(uri, req)
    return nil if res.is_a?(Net::HTTPNoContent) || res.body.nil? || res.body.empty?

    JSON.parse(res.body)
  end
end

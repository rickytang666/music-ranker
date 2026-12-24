class SpotifyTokenRefreshService
  SPOTIFY_TOKEN_URL = "https://accounts.spotify.com/api/token"

  def self.call(user)
    new(user).call
  end

  def initialize(user)
    @user = user
  end

  def call
    return unless @user.token_expired?

    response = request_new_token
    update_user_tokens(response)
  end

  private

  def request_new_token
    uri = URI(SPOTIFY_TOKEN_URL)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 10

    req = Net::HTTP::Post.new(uri)
    req["Authorization"] = "Basic #{encoded_credentials}"
    req["Content-Type"] = "application/x-www-form-urlencoded"
    req.body = URI.encode_www_form(grant_type: "refresh_token", refresh_token: @user.refresh_token)

    res = http.request(req)
    unless res.is_a?(Net::HTTPSuccess)
      # otherwise this surfaces as a generic sync failure blamed on the ranking
      Rails.logger.error "spotify token refresh failed: user #{@user.id} got #{res.code}"
      message = "spotify token refresh failed: #{res.code}"
      raise res.is_a?(Net::HTTPServerError) ? SpotifyClient::ServiceUnavailableError.new(message) : message
    end

    JSON.parse(res.body)
  rescue *SpotifyClient::NETWORK_ERRORS => e
    raise SpotifyClient::ServiceUnavailableError, "could not reach spotify: #{e.class}"
  end

  def update_user_tokens(data)
    @user.update!(
      access_token: data["access_token"],
      token_expires_at: Time.current + data["expires_in"].to_i.seconds,
      refresh_token: data.fetch("refresh_token", @user.refresh_token)
    )
  end

  def encoded_credentials
    Base64.strict_encode64("#{ENV.fetch("SPOTIFY_CLIENT_ID")}:#{ENV.fetch("SPOTIFY_CLIENT_SECRET")}")
  end
end

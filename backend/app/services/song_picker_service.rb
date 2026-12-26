# Only near-certain rules belong here: a wrongly skipped song is easy to miss, an extra one is easy to untick.
class SongPickerService
  # one bracket, or one " - " ending
  SUFFIX = /\s*[(\[（【][^)\]）】]*[)\]）】]|\s+-\s+(?:(?!\s+-\s+|\s*[(\[（【]).)*/
  # endings that name another version of the same song, any other ending may be a different song
  VERSION = /\b(?:re)?mix(?:ed)?\b|\b(?:version|edit|edition|demo|acoustic|instrumental|karaoke|remaster(?:ed)?|mono|stereo|
            voice\smemo|track\sby\strack|vault|commentary|a\s?cappella|sped\sup|slowed|rehearsal|bonus\strack|live)\b|
            版|伴奏|純音樂|纯音乐|主題曲|主题曲|插曲|片尾曲/ix
  GUEST = /\A[\s(\[（【-]*(?:feat|ft|with(?!\s+(?:me|you|us|a|the|my|your)\b))\b/i
  NUMBERED = /\b(?:pts?|parts?|vol|no)\b\.?\s*(?:\d|[ivx]+\b)/i

  LIVE = %r{live(?=\s*(?:$|[)\]）】/]|\d{4}|(?:at|from|version|album|concert|session|recording)\b|in\b(?!\s+(?:the\s+moment|love)\b)))}i
  LIVE_ENDING = /\A[\s(\[（【-]*(?:(?:recorded|performed|acoustic)\s+)?#{LIVE}/i
  LIVE_ENDING_ZH = /(?:現場|现场|演唱會|演唱会|音樂會|音乐会)(?:版|錄音|录音|live)?[\s)\]）】]*\z/i
  FILM = /電影|电影|電視|电视|劇|剧/

  CONCERT_ALBUM = /(?<!\bwe |\bto |\bi |\byou |\bme |\blong |& |\band )\b#{LIVE}|\bunplugged\b|\bin concert\b/i
  CONCERT_ALBUM_ZH = /演唱會|演唱会|音樂會|音乐会|(?:現場|现场)(?:專輯|专辑|版|錄音|录音|實錄|实录|live)/i

  SKIT = /\b(?:intro|outro|interlude|skit)\b|過場|过场/i

  TYPE_ORDER = { "album" => 0, "single" => 1 }.freeze

  def self.call(albums)
    new(albums).call
  end

  def initialize(albums)
    @albums = albums.map(&:deep_symbolize_keys)
  end

  def call
    originals = pick_originals
    @albums.map do |album|
      tracks = album[:tracks].map do |track|
        reason = unwanted(track, album) || ("repeat" unless originals.include?(track[:id]))
        track.slice(:id, :title, :artist_name, :duration_ms).merge(skip_reason: reason)
      end
      album.slice(:id, :name, :image_url).merge(tracks: tracks)
    end
  end

  private

  def unwanted(track, album)
    if !track[:credited] then "other artist"
    elsif live?(track[:title]) || concert?(album) then "live"
    elsif track[:duration_ms] < 60_000 then "under 1 minute"
    elsif track[:duration_ms] < 90_000 && track[:title].match?(SKIT) then "intro or skit"
    end
  end

  def live?(title)
    title.scan(SUFFIX).any? do |suffix|
      suffix.match?(LIVE_ENDING) || (suffix.match?(LIVE_ENDING_ZH) && !suffix.match?(FILM))
    end
  end

  def concert?(album)
    # a single is named after its song, and songs can be called "Let Me Live" or "演唱會"
    return false if album[:tracks].any? { |t| t[:title].casecmp?(album[:name]) }

    album[:name].match?(CONCERT_ALBUM) || (album[:name].match?(CONCERT_ALBUM_ZH) && !album[:name].match?(/[+＋]/))
  end

  def version?(suffix)
    suffix.match?(VERSION) && !suffix.match?(NUMBERED)
  end

  def pick_originals
    candidates = @albums.flat_map do |album|
      album[:tracks].reject { |t| unwanted(t, album) }.map { |t| [t, album] }
    end
    candidates.group_by { |track, _| song_key(track[:title]) }
              .map { |_, versions| versions.min_by { |t, a| originality(t, a) }.first[:id] }
              .to_set
  end

  def originality(track, album)
    [
      track[:title].scan(SUFFIX).any? { |suffix| version?(suffix) } ? 1 : 0,
      TYPE_ORDER.fetch(album[:type], 2),
      # special editions can come out before the standard one
      album[:name].match?(SUFFIX) ? 1 : 0,
      album[:release_date].to_s
    ]
  end

  def song_key(title)
    base = title.gsub(SUFFIX) { |suffix| version?(suffix) || suffix.match?(GUEST) ? "" : suffix }
    # "In the Flesh" and "In the Flesh?" are different songs
    base.downcase.tr("？！＋", "?!+").gsub(/[^\p{L}\p{N}?!+]/, "").presence || title
  end
end

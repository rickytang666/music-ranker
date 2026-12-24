require "rails_helper"

RSpec.describe SongPickerService do
  let(:ids) { (1..).each }

  def track(title, seconds: 200, credited: true)
    { id: ids.next, title: title, artist_name: "Artist", duration_ms: seconds * 1000, credited: credited }
  end

  def album(name, tracks, type: "album", release_date: "2020-01-01")
    { id: name, name: name, type: type, release_date: release_date, image_url: "art", tracks: tracks }
  end

  def reasons(*albums)
    SongPickerService.call(albums).flat_map { |a| a[:tracks] }.map { |t| [t[:title], t[:skip_reason]] }
  end

  def ticked(*albums) = reasons(*albums).select { |_, reason| reason.nil? }.map(&:first)

  {
    "a track by someone else" => [["Song", { credited: false }], "other artist"],
    "a track under 1 minute" => [["Song", { seconds: 59 }], "under 1 minute"],
    "a 1 minute soundtrack piece" => [["淡水海邊", { seconds: 60 }], nil],
    "a short interlude" => [["Unity - Interlude", { seconds: 80 }], "intro or skit"],
    "a full song labelled interlude" => [["For Sale? - Interlude", { seconds: 291 }], nil],
    "a remix with no original" => [["Song - Remix", {}], nil],
    "a song with live in its name" => [["Long Live (Taylor's Version)", {}], nil],
    "a song about living" => [["Song (Where We Live)", {}], nil],
    "a song about living now" => [["Song (Live in the Moment)", {}], nil],
    "a theme from a show about a crime scene" => [["Song (電視劇《犯罪現場》主題曲)", {}], nil],
    "a concert's theme song" => [["Song (演唱會主題曲)", {}], nil]
  }.each do |name, ((title, options), reason)|
    it("#{reason ? "skips" : "keeps"} #{name}") { expect(reasons(album("Album", [track(title, **options)]))).to eq([[title, reason]]) }
  end

  ["Song - Live", "Song (Live at Wembley 1974)", "Song - Live/2011", "Song - Live Version", "Song [Live]", "Song - 快樂時代現場", "Song (現場版)", "Song - 2019 remix [Live]", "Song (Recorded Live at Home)"].each do |title|
    it("skips #{title}") { expect(reasons(album("Album", [track(title)]))).to eq([[title, "live"]]) }
  end

  ["Pulse (Live)", "The One 演唱會", "Live Again 現場專輯", "Speak Now World Tour Live", "MTV Unplugged"].each do |name|
    it("skips unlabelled tracks on #{name}") { expect(reasons(album(name, [track("Song")]))).to eq([["Song", "live"]]) }
  end

  ["Live.Love.A$AP", "The World We Live In", "Live and Let Die", "MAYHEM (World Tour Edition)", "Live, Laugh, Love", "Studio & Live", "犯罪現場", "新歌+演唱會精選"].each do |name|
    it("keeps tracks on #{name}") { expect(ticked(album(name, [track("Song")]))).to eq(["Song"]) }
  end

  it "keeps the studio tracks on a compilation that is half live" do
    expect(ticked(album("幸福", [track("飄飄飄飄"), track("垃圾 - Live Version")]))).to eq(["飄飄飄飄"])
  end

  it "keeps one version of a song, preferring the earliest plain one on an album" do
    single = album("Song", [track("Song"), track("Song - Remix")], type: "single", release_date: "2019-01-01")
    deluxe = album("Album (Deluxe)", [track("Song")], release_date: "2021-01-01")
    original = album("Album", [track("Song")], release_date: "2020-01-01")

    result = SongPickerService.call([single, deluxe, original])

    expect(result.map { |a| a[:tracks].map { |t| t[:skip_reason] } }).to eq([%w[repeat repeat], ["repeat"], [nil]])
  end

  it "prefers the standard edition over a special one released earlier" do
    deluxe = album("Album (Track by Track)", [track("Song"), track("Song - Track by Track")], release_date: "2019-12-31")
    result = SongPickerService.call([deluxe, album("Album", [track("Song")])])

    expect(result.last[:tracks].first[:skip_reason]).to be_nil
  end

  it "prefers a version with a guest over a spoken one" do
    expect(ticked(album("Album", [track("Song - Track by Track"), track("Song (feat. Guest)")]))).to eq(["Song (feat. Guest)"])
  end

  ["Let Me Live", "Live in the Moment", "演唱會"].each do |name|
    it("keeps the single #{name}") { expect(ticked(album(name, [track(name)], type: "single"))).to eq([name]) }
  end

  [
    ["Savior", "Savior - Interlude"],
    ["In the Flesh?", "In the Flesh"],
    ["Echoes - Part 1", "Echoes - Part 2"],
    ["Shine On - Pts. 1-5, Stereo Mix", "Shine On - Pts. 6-9, Stereo Mix"],
    ["長恨歌 (上)", "長恨歌 (下)"],
    ["Suite (I)", "Suite (II)"],
    ["Main Title (From \"Jaws\")", "Main Title (From \"Star Wars\")"],
    ["Stay", "Stay (With Me)"]
  ].each do |titles|
    it("treats #{titles.join(" and ")} as different songs") { expect(ticked(album("Album", titles.map { |t| track(t) }))).to eq(titles) }
  end

  ["Remix", "2023 Remaster", "Taylor's Version", "From The Vault", "Demo", "鋼琴版"].each do |ending|
    it("treats Song (#{ending}) as a repeat") { expect(ticked(album("Album", [track("Song (#{ending})"), track("Song")]))).to eq(["Song"]) }
  end

  it "treats numbered parts as different songs" do
    parts = ["Shine On (Parts 1-5)", "Shine On (Parts 6-9)", "Another Brick, Pt. 1", "Another Brick, Pt. 2"]
    expect(ticked(album("Album", parts.map { |t| track(t) }))).to eq(parts)
  end

  it "keeps different songs whose titles are only symbols" do
    expect(ticked(album("Album", [track("???"), track("!!!")]))).to eq(["???", "!!!"])
  end
end

import Foundation
// Compares the Swift cover drawing with the one the preview uses, and times it.
struct Case: Decodable { var p: Art; var px: [[Int]] }
let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var bad = 0
for c in cases {
    var fresh = Art.make(seed: c.p.seed); fresh.shape = c.p.shape
    let d = c.p.render(16)
    let off = zip([17, 120, 200], c.px).flatMap { i, want in (0..<3).map { abs(Int(d[i * 4 + $0]) - want[$0]) } }.max()!
    if fresh != c.p || off > 2 { bad += 1; print("DIFFERENT", c.p.shape, "by", off, fresh == c.p ? "" : "settings \(fresh)") }
}
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("WRONG", what) } }
// A library saved by version 2.0 must open.
let old = ##"{"tracks":[{"id":"yt_a","title":"T","artist":"A","duration":3,"size":9,"videoId":"a","added":1}],"likes":["yt_a"],"playlists":[{"id":"6BA7B810-9DAD-11D1-80B4-00C04FD430C8","name":"P","songs":["yt_a"],"art":{"seed":1,"mood":"calm","shape":"orb","colors":["#7FB7C9"],"dark":0.2,"glow":0.4,"flow":0.3}}],"plays":{"yt_a":2},"lastPlayed":{},"wanted":[],"adding":[{"id":"6BA7B810-9DAD-11D1-80B4-00C04FD430C9","videoId":"b"}],"lastCopied":"b"}"##
check((try? JSONDecoder().decode(Saved.self, from: Data(old.utf8)))?.playlists.first?.songs == ["yt_a"], "old library")
do {
    func t(_ id: String, _ at: Double) -> Track { Track(id: id, title: id, artist: "A", duration: 1, size: 0, videoId: id, added: at) }
    var s = Saved(); s.tracks = [t("a", 1), t("b", 5), t("c", 4), t("d", 9)]
    s.playlists = [Playlist(name: "Mine", songs: ["a"]), Playlist(name: "Saved", songs: ["b", "c", "gone"], source: "OLAK5uy_x")]
    s.startHistory()
    check(s.history?.map(\.title) == ["d", "Saved", "a"] && s.history?[1].songs == ["b", "c"] && s.playlists.map(\.isAlbum) == [false, true], "history from an older library")
    s.history = []; s.startHistory(); check(s.history == [], "history starts once")
}
check(YouTube.list(in: "https://www.youtube.com/playlist?list=PLabc_-1&si=x") == "PLabc_-1", "playlist link")
check(YouTube.list(in: "https://music.youtube.com/playlist?list=OLAK5uy_abc") == "OLAK5uy_abc", "album link")
check(YouTube.list(in: "https://youtu.be/keepsong003?list=PLabc&si=x") == "PLabc", "song in a playlist")
check(YouTube.id(in: "https://www.youtube.com/watch?v=keepsong003&list=RDkeepsong003") == "keepsong003" && YouTube.list(in: "https://www.youtube.com/watch?v=keepsong003&list=RDkeepsong003") == nil, "mix is one song")
check(YouTube.id(in: "https://www.youtube.com/playlist?list=PLabc") == nil && YouTube.list(in: "https://youtu.be/keepsong003") == nil, "plain links")
check(Spotify.link(in: "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=x") == "playlist/37i9dQZF1DXcBWIGoYBM5M", "spotify playlist")
check(Spotify.link(in: "Listen https://open.spotify.com/intl-de/track/4cOdK2wGLETKBW3PvgPWqT") == "track/4cOdK2wGLETKBW3PvgPWqT", "spotify song")
check(Spotify.link(in: "https://open.spotify.com/artist/0gxyHStUsqpMadRV0Di1Qt") == nil && Spotify.link(in: "https://youtu.be/keepsong003") == nil, "not a spotify list")
if CommandLine.arguments.count > 3, let html = try? String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8) { let p = Spotify.read(html); print("spotify page", p?.title ?? "unreadable", p?.songs.count ?? 0); check(p != nil && p!.songs.count >= 20 && p!.songs.allSatisfy { ($0.duration ?? 0) > 30 && !$0.artist.isEmpty }, "real spotify page") }
check(SoundCloud.link(in: "Listen to Shelter https://soundcloud.com/porter-robinson/shelter?utm_source=clipboard") == "soundcloud.com/porter-robinson/shelter", "soundcloud song")
check(SoundCloud.link(in: "https://m.soundcloud.com/forss/sets/soulhack") == "soundcloud.com/forss/sets/soulhack" && SoundCloud.link(in: "https://on.soundcloud.com/AbC123") == "on.soundcloud.com/AbC123", "soundcloud list and short link")
check(SoundCloud.link(in: "https://soundcloud.com/forss") == nil && SoundCloud.link(in: "https://soundcloud.com/you/likes") == nil && SoundCloud.link(in: "https://youtu.be/keepsong003") == nil, "not a soundcloud song")
let sc = SoundCloud.read(Data(#"{"title":"Never Be Like You feat. Kai by Flume","author_name":"Flume"}"#.utf8)), sc2 = SoundCloud.read(Data(#"{"title":"Lil Peep - Star Shopping by Uploads","author_name":"Uploads"}"#.utf8))
check(sc?.title == "Never Be Like You feat. Kai" && sc?.artist == "Flume" && sc2?.title == "Star Shopping" && sc2?.artist == "Lil Peep", "soundcloud names")
func item(_ v: String?, _ t: String, _ a: String, _ d: Double) -> Item { Item(videoId: v, title: t, artist: a, duration: d) }
let want = item(nil, "Dai Dai (feat. X)", "Shakira, Burna Boy", 223)
check(Spotify.best(want, [item("1", "Dai Dai (Live)", "Shakira", 260), item("2", "Dai Dai", "Shakira & Burna Boy", 224), item("3", "Dai Dai Remix", "DJ", 223)])?.item.videoId == "2", "picks the same song")
check(Spotify.best(want, [item("1", "Something Else", "Nobody", 100)]) == nil, "nothing alike")
// Lyrics: LRC lines, the line being sung, and which record to believe. All invented.
do {
    let lrc = "[ti:Demo]\r\n[00:12.50] second\r\n[00:02.00][01:05.250] sung twice\r\n\r\nno stamp\r\n[00:75.00] bad\r\n[00:20]\r\n"
    let lines = Lyrics.parse(lrc)
    check(lines.map(\.text) == ["sung twice", "second", "", "sung twice"] && lines.map(\.time) == [2, 12.5, 20, 65.25], "lrc lines \(lines)")
    check(Lyrics.parse("[offset:+500]\n[00:00.20] a\n[00:03.00] b").map(\.time) == [0, 2.5], "lrc offset")
    let song = Lyrics(lines: lines)
    let at: [Int?] = [0, 1.75, 1.85, 12.2, 12.35, 999].map { song.line(at: $0) }
    check(at == [nil, nil, 0, 0, 1, 3], "current line \(at)")
    func record(_ t: String, _ a: String, _ d: Double) -> Lyrics.Record { Lyrics.Record(trackName: t, artistName: a, duration: d, plainLyrics: "plain words", syncedLyrics: "[00:01.00] timed words") }
    func pick(_ r: Lyrics.Record, _ d: Double) -> Lyrics { Lyrics.pick([r], title: "Paper Boat (Official Video)", artist: "Ann Vale, Bo", duration: d) }
    check(pick(record("Paper Boat", "Ann Vale; Cy", 102.5), 100).lines.count == 1, "timed lyrics within 3 s")
    check(pick(record("Paper Boat", "Ann Vale", 110), 100) == Lyrics(plain: "plain words"), "another length, words only")
    check(pick(record("Paper Boat 2.0", "Ann Vale", 100), 100).isNone && pick(record("Paper Boat", "Someone", 100), 100).isNone, "another song")
}
let groups = Artists.groups([("1", "Hozier"), ("2", "Hozier & Bear"), ("3", "Hozier - Topic"), ("4", "Marlo & the Quiet"), ("5", "Marlo & the Quiet"), ("6", "Solo"), ("7", "Peso Pluma, Anitta"), ("8", "Anitta")])
check(groups.map(\.name) == ["Hozier", "Anitta", "Marlo & the Quiet"] && groups.first?.songs == ["1", "2", "3"], "artists \(groups)")
// A Spotify export: the zip, what is in it, and a year of it.
do {
    let packed = (try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))) ?? Data()
    let files = Zip.files(packed)
    let names = files.map { $0.name.components(separatedBy: "/").last ?? "" }.sorted()
    check(names == ["Playlist1.json", "StreamingHistory_music_0.json", "Userdata.json", "YourLibrary.json"], "zip names \(names)")
    check(files.allSatisfy { (try? JSONSerialization.jsonObject(with: $0.data)) != nil }, "zip stored and deflated")
    let noise = Data((0..<5000).map { _ in UInt8.random(in: 0...255) })
    check(Zip.files(Data()).isEmpty && Zip.files(noise).isEmpty, "zip of nothing")
    for n in [1, 21, 22, packed.count / 2, packed.count - 1] { check(Zip.files(Data(packed.prefix(max(0, n)))).isEmpty, "zip cut to \(n)") }
    check(Zip.files(Data(packed.suffix(100))).isEmpty, "zip without its start")

    var data = SpotifyData()
    for f in files { data.read(f.data) }
    let lists = data.lists.map { "\($0.name): \($0.songs.count)" }.sorted()
    check(lists == ["Late drive 2: 1", "Late drive: 3"], "spotify lists \(lists)")
    check(data.liked.count == 2 && data.albums.count == 1, "spotify library")
    check(data.year.count == 26 && data.all.isEmpty, "spotify listens \(data.year.count) \(data.all.count)")

    check(SpotifyData.when("2026-03-01 18:05") == 1772388300, "short history time")
    check(SpotifyData.when("2026-03-01T18:05:09Z") == 1772388309, "long history time")
    var long = SpotifyData()
    long.read(Data(#"[{"ts":"2026-03-01T18:05:09Z","ms_played":45000,"master_metadata_track_name":"T","master_metadata_album_artist_name":"A"},{"ts":"2026-03-01T18:09:00Z","ms_played":45000,"master_metadata_track_name":null,"master_metadata_album_artist_name":null}]"#.utf8))
    check(long.all == [Listen(at: 1772388309, s: 45, t: "T", a: "A", p: true)] && long.year.isEmpty, "long history")

    // Playlists of any length: an exporter's table, plain lines, and copied song links.
    var tables = SpotifyData()
    tables.read(Data("\u{FEFF}\"Track URI\",\"Track Name\",\"Artist Name(s)\"\r\nx,\"Say \"\"Yes\"\", Again\",\"A;B\"\r\nx,\"Two\nLines\",C\r\n".utf8), name: "Mix.csv")
    tables.read(Data("Artist;Album;Title\nD;x;E, F\n".utf8), name: "Mix.csv")
    tables.read(Data("G - H - Live\nno dash\n".utf8), name: "Lines.txt")
    tables.read(Data("Channel Id,Channel Title\n1,I - J\n".utf8), name: "subscriptions.csv")
    let got = tables.lists.map { "\($0.name): " + $0.songs.map { "\($0.artist)|\($0.title)" }.joined(separator: "/") }
    check(got == ["Mix: A, B|Say \"Yes\", Again/C|Two\nLines", "Mix 2: D|E, F", "Lines: G|H - Live"], "tables \(got)")
    let one = "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT", two = "https://open.spotify.com/track/0gxyHStUsqpMadRV0Di1Qt"
    check(Spotify.tracks(in: "\(one)\n\(two)?si=x\n\(one)") == ["track/4cOdK2wGLETKBW3PvgPWqT", "track/0gxyHStUsqpMadRV0Di1Qt"] && Spotify.tracks(in: one + two).count == 2, "many song links")

    // YouTube's history: only music counts, in any language.
    func seen(_ title: String, _ by: String, _ host: String = "www", _ header: String = "YouTube") -> [String: Any] {
        ["header": header, "title": title, "titleUrl": "https://\(host).youtube.com/watch?v=x", "subtitles": [["name": by]], "time": "2026-03-01T18:05:09.000Z"]
    }
    func history(_ e: [[String: Any]]) -> [Listen] { var d = SpotifyData(); d.read((try? JSONSerialization.data(withJSONObject: e)) ?? Data()); return d.tube }
    let few = history([seen("Watched One", "A - Topic"), seen("Watched Two", "B", "music"), seen("Watched Three", "C", "www", "YouTube Music"), seen("Watched Cooking", "Chef")])
    check(few.map { "\($0.a)|\($0.t)" } == ["A|One", "B|Two", "C|Three"] && few.first?.at == 1772388309 && few.first?.s == 180, "youtube history")
    check(history((1...20).map { seen("\($0) angesehen", "A - Topic") }).first?.t == "1", "title verb after the name")
    check(history((1...20).map { seen("Вы посмотрели \($0)", "A - Topic") }).first?.t == "1", "title verb of two words")

    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
    let sum = Year(2026, data.year, utc)
    check(sum.songs.first?.title == "Harbour Lights" && sum.songs.first?.plays == 9, "top song")
    check(sum.artists.first?.title == "Ines Okafor" && sum.artists.first?.plays == 14, "top artist")
    let short = sum.songs.first { $0.title == "Undertow" }
    check(short?.plays == 1 && short?.seconds == 249, "half a minute makes a play")
    check(sum.plays == 24 && sum.seconds == 5769, "only 2026: \(sum.plays) \(sum.seconds)")

    func heard(_ at: Double) -> Listen { Listen(at: at, s: 60, t: "T", a: "A", p: true) }
    let joined = Year.join([heard(500), heard(3000), heard(9000)], [heard(1000), heard(5000)]).map { $0.at }.sorted()
    check(joined == [500, 1000, 5000, 9000], "join \(joined)")
    check(Year.key("T", "A, B") == Year.key("T", "A"), "lead artist")

    // Month by month: the last second of January and the first of February, and at most five.
    let february = 1769904000.0
    func played(_ t: String, _ at: Double, _ n: Int) -> [Listen] { Array(repeating: Listen(at: at, s: 60, t: t, a: "A", p: true), count: n) }
    var border = played("Before", february - 1, 1) + [Listen(at: february, s: 10, t: "Skipped", a: "A", p: false)]
    for n in 1...6 { border += played("Song \(n)", february, n) }
    let split = Year(2026, border, utc)
    check(split.top.count == 12 && split.top[0].map(\.title) == ["Before"] && split.top[2].isEmpty, "month border")
    check(split.top[1].map(\.title) == ["Song 6", "Song 5", "Song 4", "Song 3", "Song 2"], "month list \(split.top[1].map(\.title))")

    var songs = (1...5).map { (title: "S\($0)", artist: "A") }
    songs.append((title: "S1", artist: "A"))
    let shown = Year.example(songs, 2026, utc), again = Year.example(songs, 2026, utc)
    check(shown.made && shown.top.count == 12 && shown.top.allSatisfy { $0.count == 5 }, "example months")
    func told(_ y: Year) -> [String] { (y.songs + y.top.flatMap { $0 }).map { "\($0.id) \($0.plays)" } }
    check(told(shown) == told(again), "example is the same twice")
    check(Set(shown.top.compactMap { $0.first?.id }).count == 5 && Year.example([], 2026, utc).songs.isEmpty, "example changes its favorite")
}
// The weekly mix.
do {
    func songs(_ t: [String], _ by: (Int) -> String) -> [Item] { t.enumerated().map { Item(videoId: $1, title: $1, artist: by($0), duration: 200) } }
    let known = Mixer.name("Known (Live)", "A"), shared = Item(videoId: "both", title: "Both", artist: "Z", duration: 200)
    let one = songs((1...20).map { "a\($0)" }) { "Artist \($0)" } + [shared, Item(videoId: "k", title: "KNOWN!", artist: "A, B", duration: 200), Item(videoId: "long", title: "Long", artist: "L", duration: 3600)]
    let two = songs((1...20).map { "b\($0)" }) { _ in "Same" } + [shared]
    let mix = Mixer.pick([.init(weight: 1, items: one), .init(weight: 1, items: two)], known: [known], past: [Mixer.name("a1", "Artist 0")], heard: [])
    let names = mix.map(\.title)
    check(names.first == "Both" || names.prefix(3).contains("Both"), "agreement counts \(names.prefix(5))")
    check(!names.contains("KNOWN!") && !names.contains("Long") && !names.contains("a1"), "known, long and past songs stay out")
    check(mix.filter { $0.artist == "Same" }.count == 2 && Set(names).count == names.count, "two songs by one artist at most")
    check(Mixer.pick([], known: [], past: [], heard: []).isEmpty, "a mix of nothing")
    let utc = TimeZone(secondsFromGMT: 0)!
    check(Mixer.week(Date(timeIntervalSince1970: 1798415999), utc) == "2026-12-21" && Mixer.week(Date(timeIntervalSince1970: 1798416000), utc) == "2026-12-28", "weeks begin on Monday")
}
// The streaming list.
do {
    func sound(_ g: String, _ n: String, _ d: String) -> String { "#EXT-X-MEDIA:URI=\"https://x/\(g)\(n)\",TYPE=AUDIO,GROUP-ID=\"\(g)\",NAME=\"\(n)\",DEFAULT=\(d),AUTOSELECT=YES" }
    func picture(_ w: Int, _ h: Int, _ rate: Int, _ g: String, _ codec: String = "avc1.4D401F") -> String { "#EXT-X-STREAM-INF:BANDWIDTH=\(rate),CODECS=\"\(codec),mp4a.40.2\",RESOLUTION=\(w)x\(h),AUDIO=\"\(g)\",SUBTITLES=\"vtt\",CLOSED-CAPTIONS=NONE\nhttps://x/\(w)-\(rate)" }
    let pictures = [picture(426, 240, 200, "233"), picture(426, 240, 300, "234"), picture(1920, 800, 4000, "234"), picture(1280, 534, 1500, "234"), picture(3840, 1600, 9000, "234", "vp09.00.41.08")].joined(separator: "\n")
    let one = Manifest("#EXTM3U\n" + sound("233", "Default", "YES") + "\n" + sound("234", "Default", "YES") + "\n" + pictures)
    check(one?.sound == "https://x/234Default" && one?.heights == [1080, 720, 240], "streaming list \(one?.heights ?? [])")
    check(one?.only(nil) == nil, "a plain list is used as it is")
    let small = one?.only(480) ?? "", big = one?.only(1080) ?? ""
    check(small.contains("https://x/426-300") && !small.contains("1280") && !small.contains("vtt") && small.contains("234Default") && !small.contains("233Default"), "a size that is not there gives the next smaller")
    check(big.contains("1920-4000") && big.components(separatedBy: "STREAM-INF").count == 2, "one size only")
    let dubs = Manifest([sound("234", "Deutsch - dubbed", "YES"), sound("234", "English - original", "NO"), picture(640, 360, 500, "234")].joined(separator: "\n"))
    check(dubs?.sound == "https://x/234English - original" && dubs?.only(nil)?.contains("dubbed") == false && dubs?.only(nil)?.contains("original\",DEFAULT=YES") == true, "the original language")
    check(Manifest("<html>") == nil && Manifest.size(1080, 1920) == 1080 && Manifest.size(1440, 1080) == 1080 && Manifest.size(256, 144) == 144, "sizes")
}
// The toys.
do {
    let hum = stride(from: 0.0, to: Double(Water.seconds), by: 0.01).map(Water.tone)
    check(hum.allSatisfy { (100...320).contains($0.hz) && (0...1).contains($0.level) } && hum.filter { $0.level > 0.9 }.count > hum.count * 9 / 10, "water sound")
    check(Pad.hz(0) == 220 && abs(Pad.hz(0.999) - 220 * pow(2, 34.0 / 12)) < 0.01 && Pad.hz(-1) == 220 && Pad.hz(5) == Pad.hz(0.999), "finger pad")
}
// The equalizer's numbers.
check(Tones.presets.allSatisfy { $0.gains.count == 10 }, "ten gains a preset")
check(Tones.preamp(Tones.bands(Tones.flat)) == 0, "flat keeps the level")
check(Tones.preamp(Tones.bands(Tones.gains("bass"))) <= -6, "bass preamp \(Tones.preamp(Tones.bands(Tones.gains("bass"))))")
check(Tones.models.allSatisfy { Tones.peak(Tones.headphones($0.id)) < 6.5 }, "headphone boost \(Tones.models.map { Tones.peak(Tones.headphones($0.id)) })")
check(Tones.preset(words: "MONTAGEM CORAL DJ") == "phonk" && Tones.preset(words: "Harbour Lights") == nil, "genre from words")
check(Tones.preset(genre: "Hip-Hop/Rap") == "hiphop" && Tones.preset(genre: "Alternative") == "rock" && Tones.preset(genre: "K-Pop") == "pop" && Tones.preset(genre: "Fado") == "flat", "genre mapping")
for s in Art.Shape.allCases { var a = Art.make(seed: 5); a.shape = s; let t = Date(); _ = a.render(440); print(s, Int(Date().timeIntervalSince(t) * 1000), "ms") }
print(bad == 0 ? "all checks pass" : "failed: \(bad)"); exit(bad == 0 ? 0 : 1)

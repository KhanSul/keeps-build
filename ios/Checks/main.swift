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
}
for s in Art.Shape.allCases { var a = Art.make(seed: 5); a.shape = s; let t = Date(); _ = a.render(440); print(s, Int(Date().timeIntervalSince(t) * 1000), "ms") }
print(bad == 0 ? "all checks pass" : "failed: \(bad)"); exit(bad == 0 ? 0 : 1)

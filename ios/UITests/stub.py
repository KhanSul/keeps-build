"""Local stand-in for YouTube, for UI tests: canned replies, invented songs, generated tones."""
import argparse
import hashlib
import json
import re
import socket
import threading
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer
from urllib.parse import parse_qs, urlsplit

FIXTURES = Path(__file__).resolve().parent / "Fixtures"
CAP = 100000      # last byte a capped (odd) visitor may ask for
DELAY = 4         # seconds before keepsong007's media body

# title, artist, album, seconds; the n-th is Fixtures/s<n>.m4a and s<n>.jpg
TRACKS = [
    ("Harbour Lights", "Ines Okafor", "Tidewater", 43),
    ("Paper Lanterns", "Marlo & the Quiet", "Night Market", 46),
    ("Leaving Again", "Northbound Choir", "Long Roads", 49),
    ("Ночной поезд", "Тихая вода", "Станции", 52),
    ("Small Hours", "Ines Okafor", "Tidewater", 55),
    ("Undertow", "Sable Coast", "Low Water", 58),
    ("Open Window", "Juniper Vale", "Spare Rooms", 61),
    ("Saturn Is Leaving", "Marlo & the Quiet", "Night Market", 64),
    ("Glass Garden", "Velvet Harbor", "Orchard", 43),   # only in the recommendations; sounds like the first
    ("Tin Roof", "Marlo & the Quiet", "Night Market", 43),   # only from the SoundCloud link
]
SONGS = {
    f"keepsong{n:03}": dict(id=f"keepsong{n:03}", title=t, artist=a, album=al, seconds=s,
                            audio=(FIXTURES / f"s{n if n < 9 else 1}.m4a").read_bytes(),
                            cover=(FIXTURES / f"s{n if n < 9 else 1}.jpg").read_bytes())
    for n, (t, a, al, s) in enumerate(TRACKS, 1)
}

# only in genre playlists, so the weekly mix has songs that are new
GENRE = {f"genresong{n:02}": {**SONGS[f"keepsong{n:03}"], "id": f"genresong{n:02}", "title": f"New song {n}", "artist": f"New artist {n}"} for n in range(1, 9)}
# 44 minutes long and never downloaded, only streamed
LONG = {"longsong001": {**SONGS["keepsong001"], "id": "longsong001", "title": "Long Mix", "artist": "Somebody Else", "seconds": 2640},
        # the connection dies after twelve seconds of it
        "brokensong1": {**SONGS["keepsong001"], "id": "brokensong1", "title": "Cut Short", "artist": "Somebody Else", "seconds": 600}}
ALL = SONGS | GENRE | LONG
CHUNK, SCREENS = 260 * 1024 / 44100, {   # one sound piece is 260 AAC frames
    240: (426, 200000), 360: (640, 500000), 720: (1280, 1500000), 1080: (1920, 4000000)}


VIDEO = (FIXTURES / "v.mp4").read_bytes()
EXPORT = (FIXTURES / "spotify.zip").read_bytes()   # a small made-up Spotify data export
MIX = [8, 1, 5]   # the songs of the Spotify list that exist here
KEY = "stubkey"


def spotify(base, kind):
    """The embed page of open.spotify.com, with the one part Keeps reads."""
    if kind == "track":
        s = SONGS["keepsong002"]
        entity = {"type": "track", "name": s["title"], "artists": [{"name": s["artist"]}], "duration": s["seconds"] * 1000}
    else:
        songs = [SONGS[f"keepsong{n:03}"] for n in MIX]
        lines = [(s["title"], s["artist"], s["seconds"]) for s in songs]
        lines.insert(1, ("Nowhere To Be Found", "Nobody\u00a0Atall", 200))
        entity = {"type": "playlist", "name": "Spotify mix", "trackList": [
            {"title": t, "subtitle": a, "duration": s * 1000, "entityType": "track"} for t, a, s in lines]}
    entity["coverArt"] = {"sources": [{"url": f"{base}/img/keepsong002.jpg", "width": 640, "height": 640}]}
    data = {"props": {"pageProps": {"state": {"data": {"entity": entity}}}}}
    return f'<html><script id="__NEXT_DATA__" type="application/json">{json.dumps(data)}</script></html>'.encode()


# LRCLIB, with invented words: one song with timed lines, one with plain ones, one instrumental.
LYRICS = {
    "Harbour Lights": dict(syncedLyrics="[00:01.00] The stub sings its first line\n[00:06.00] Then a second one follows\n"
                                       "[00:11.00]\n[00:16.00] A third after the break\n[00:30.00] And a last one to tap",
                           plainLyrics="The stub sings its first line\nThen a second one follows"),
    "Paper Lanterns": dict(plainLyrics="Words without any timing\nwritten for a test"),
    "Undertow": dict(instrumental=True),
}


def lyrics(query):
    """The records that fit a question to /api/get or /api/search."""
    asked = f"{query.get('track_name', '')} {query.get('q', '')}".casefold()
    return [{"trackName": s["title"], "artistName": s["artist"], "duration": float(query.get("duration", s["seconds"])),
             "instrumental": False, "plainLyrics": None, "syncedLyrics": None, **LYRICS[s["title"]]}
            for s in SONGS.values() if s["title"] in LYRICS and s["title"].casefold() in asked]


def signed_in(headers):
    """Checks the stamp the way YouTube does: sha1 of time, key and site."""
    m = re.fullmatch(r"SAPISIDHASH (\d+)_(\w+)", headers.get("Authorization") or "")
    site = headers.get("X-Origin") or ""
    return bool(m) and f"SAPISID={KEY}" in (headers.get("Cookie") or "") and hashlib.sha1(f"{m[1]} {KEY} {site}".encode()).hexdigest() == m[2]


def home():
    def chip(name):
        return {"chipCloudChipRenderer": {"text": {"simpleText": name}, "navigationEndpoint": {"continuationCommand": {"token": "feed" + name}}}}

    return {"header": {"feedFilterChipBarRenderer": {"contents": [chip(n) for n in ("All", "Music", "Podcasts", "Live")]}}}


def feed(name):
    def video(i, title, by, length):
        return {"richItemRenderer": {"content": {"lockupViewModel": {
            "contentId": i, "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
            "contentImage": {"overlays": [{"thumbnailBadgeViewModel": {"text": length}}]},
            "metadata": {"lockupMetadataViewModel": {"title": {"content": title}, "metadata": {"contentMetadataViewModel": {
                "metadataRows": [{"metadataParts": [{"text": {"content": by}}, {"text": {"content": "1M"}}]}]}}}}}}}}

    items = [video("keepsong009", "Velvet Harbor - Glass Garden (Official Video)", "Harbor TV", "0:43"),
             video("keepsong001", "Harbour Lights", "Ines Okafor", "0:43"),
             video("livenow0001", "A live stream", "Somebody", "LIVE")] if name == "Music" else [
             video("podcast0001", "Talking about records", "The Record Room", "1:02:10")]
    return {"onResponseReceivedActions": [{"reloadContinuationItemsCommand": {"continuationItems": items}}]}


class State:
    def __init__(self):
        self.lock = threading.Lock()
        self.visitors = 0
        self.log = []
        self.failed_once = False


def runs(*texts):
    return {"runs": [{"text": t} for t in texts]}


def byline(song, last):
    return runs(song["artist"], " • ", song["album"], " • ", last)


def thumbnails(base, song):
    url = f"{base}/img/{song['id']}.jpg"
    return {"thumbnails": [{"url": url, "width": s, "height": s} for s in (60, 544)]}


def later(names, name, n, seconds):
    """A piece of a stream in its nth round, so a short one can go round without a break, as in a real long stream."""
    out, ticks = bytearray((FIXTURES / f"{name}.ts").read_bytes()), round(n * seconds * 90000)
    whole = b"".join((FIXTURES / f"{f}.ts").read_bytes() for f in names)   # packets are counted on over the rounds
    count = Counter((whole[p + 1] & 31, whole[p + 2]) for p in range(0, len(whole), 188) if whole[p + 3] & 0x10)
    def stamp(i):
        b = out[i:i + 5]
        t = ((b[0] >> 1 & 7) << 30 | b[1] << 22 | (b[2] >> 1) << 15 | b[3] << 7 | b[4] >> 1) + ticks
        out[i:i + 5] = bytes([b[0] & 0xF1 | (t >> 30 & 7) << 1, t >> 22 & 255, (t >> 15 & 127) << 1 | 1, t >> 7 & 255, (t & 127) << 1 | 1])
    for p in range(0, len(out), 188):
        i = p + 4
        out[p + 3] = out[p + 3] & 0xF0 | (out[p + 3] + n * count[out[p + 1] & 31, out[p + 2]]) & 15
        if out[p + 3] & 0x20:
            if out[i] and out[i + 1] & 0x10:
                clock = (int.from_bytes(out[i + 2:i + 6], "big") << 1 | out[i + 6] >> 7) + ticks
                out[i + 2:i + 7] = (clock >> 1 & 0xFFFFFFFF).to_bytes(4, "big") + bytes([(clock & 1) << 7 | out[i + 6] & 127])
            i += 1 + out[i]
        if out[p + 1] & 0x40 and out[p + 3] & 0x10 and out[i:i + 3] == b"\0\0\1":
            for k in range({2: 1, 3: 2}.get(out[i + 7] >> 6, 0)):
                stamp(i + 9 + 5 * k)
    return bytes(out)


def hls(base, song, name):
    """YouTube's streaming list: the sound, which goes round in one short piece, and the picture in several sizes."""
    at = f"{base}/hls/{song['id']}"
    if name == "master":
        lines = [f'#EXT-X-MEDIA:URI="{at}/sound.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,AUTOSELECT=YES']
        for height, (width, rate) in SCREENS.items():
            lines += [f'#EXT-X-STREAM-INF:BANDWIDTH={rate},CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION={width}x{height},FRAME-RATE=30,AUDIO="234",CLOSED-CAPTIONS=NONE', f"{at}/{height}.m3u8"]
        return "\n".join(["#EXTM3U", "#EXT-X-INDEPENDENT-SEGMENTS"] + lines) + "\n"
    if name == "sound":
        pieces = [(CHUNK, f"a.ts?n={n}") for n in range(round(song["seconds"] / CHUNK))]
    else:
        found = re.findall(r"#EXTINF:([\d.]+),\s+(\S+)", (FIXTURES / "v.m3u8").read_text())
        pieces = [(float(s), f"{f}?n={n}") for n in range(song["seconds"] // 43 + 1) for s, f in found]
    out = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-TARGETDURATION:20"]
    for seconds, file in pieces:
        out += [f"#EXTINF:{seconds:.6f},", f"{at}/{file}"]
    return "\n".join(out + ["#EXT-X-ENDLIST"]) + "\n"


def genre_lists(query):
    """Playlists named after a genre. Nobody made one for nonsense."""
    if "nonsense" in query.casefold():
        return nest([])
    return nest([{"musicResponsiveListItemRenderer": {"flexColumns": [{"musicResponsiveListItemFlexColumnRenderer": {"text": runs(query + " hits")}}],
                  "navigationEndpoint": {"browseEndpoint": {"browseId": "VLRDCLAK5uy_any"}}}}])


def nest(items):
    return {"contents": {"tabbedRenderer": {"tabs": [{"tabRenderer": {"content": {
        "sectionListRenderer": {"contents": [{"shelfRenderer": {"contents": items}}]}}}}]}}}


def rows(base, songs):
    def column(text):
        return {"musicResponsiveListItemFlexColumnRenderer": {"text": text}}

    return nest([{"musicResponsiveListItemRenderer": {
        "playlistItemData": {"videoId": s["id"]},
        "flexColumns": [column(runs(s["title"])), column(byline(s, "1:00"))],
        "thumbnail": {"musicThumbnailRenderer": {"thumbnail": thumbnails(base, s)}},
    }} for s in songs])


LIST = [f"keepsong{n:03}" for n in (8, 2, 5, 1, 7, 4, 6)]  # 003 stays new for the copied-link test


def more(token):
    return {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": token}}}}


def playlist(base, page):
    def items(ids):
        found = rows(base, [SONGS[i] for i in ids])
        return found["contents"]["tabbedRenderer"]["tabs"][0]["tabRenderer"]["content"]["sectionListRenderer"]["contents"][0]["shelfRenderer"]["contents"]

    if page == 2:
        return {"onResponseReceivedActions": [{"appendContinuationItemsAction": {"continuationItems": items(LIST[4:])}}]}
    return {"contents": {"twoColumnBrowseResultsRenderer": {
        "tabs": [{"musicResponsiveHeaderRenderer": {"title": runs("Road songs")}}],
        "secondaryContents": {"sectionListRenderer": {
            "contents": [{"musicPlaylistShelfRenderer": {"contents": items(LIST[:4]) + [more("page2")]}}],
            "continuations": [more("suggestions")]}}}}}


ALBUM = ("OLAK5uy_nightmarket", "Night Market", "Marlo & the Quiet", (2, 8, 10))
ARTISTS_ONLY, ALBUMS_ONLY = "EgWKAQIgAWoKEAkQBRAKEAMQBA==", "EgWKAQIYAWoKEAkQBRAKEAMQBA=="


def found_album(base):
    return nest([{"musicResponsiveListItemRenderer": {
        "flexColumns": [{"musicResponsiveListItemFlexColumnRenderer": {"text": t}} for t in
                        (runs(ALBUM[1]), runs("Album", " • ", ALBUM[2], " • ", "2024"))],
        "overlay": {"playlistId": ALBUM[0]}, "thumbnail": thumbnails(base, SONGS["keepsong002"])}}])


def found_artist(base, name="Marlo & the Quiet"):
    return {"musicResponsiveListItemRenderer": {
        "flexColumns": [{"musicResponsiveListItemFlexColumnRenderer": {"text": runs(name)}}],
        "navigationEndpoint": {"browseEndpoint": {"browseId": "UCmarlo"}}, "thumbnail": thumbnails(base, SONGS["keepsong002"])}}


def artist_page(base):
    def part(title, tiles):
        return {"musicCarouselShelfRenderer": {"header": {"musicCarouselShelfBasicHeaderRenderer": {"title": runs(title)}},
                                               "contents": [{"musicTwoRowItemRenderer": t} for t in tiles]}}

    picture = {"thumbnailRenderer": thumbnails(base, SONGS["keepsong002"])}
    return nest([{"musicShelfRenderer": rows(base, [SONGS["keepsong002"], SONGS["keepsong008"]])},
                 part("Albums", [{"title": runs(ALBUM[1]), "subtitle": runs("2024"), "overlay": {"playlistId": ALBUM[0]}, **picture}]),
                 part("Fans might also like", [{"title": runs("Velvet Harbor"), "navigationEndpoint": {"browseEndpoint": {"browseId": "UCvelvet"}}, **picture}])])


def album(base):
    """An album comes without a title; each song names it in its third column."""
    songs = [{"musicResponsiveListItemRenderer": {
        "playlistItemData": {"videoId": s["id"]}, "thumbnail": thumbnails(base, s),
        "flexColumns": [{"musicResponsiveListItemFlexColumnRenderer": {"text": runs(t)}} for t in (s["title"], s["artist"], ALBUM[1])],
    }} for s in (SONGS[f"keepsong{n:03}"] for n in ALBUM[3])]
    return nest([{"musicPlaylistShelfRenderer": {"contents": songs}}])


def radio(base, first):
    songs = sorted(SONGS.values(), key=lambda s: s["id"] != first)
    return nest([{"playlistPanelVideoRenderer": {
        "videoId": s["id"],
        "title": runs(s["title"]),
        "longBylineText": byline(s, "2024"),
        "lengthText": runs("1:00"),
        "thumbnail": thumbnails(base, s),
    }} for s in songs])


def search(base, query):
    q = query.casefold()
    found = [s for s in (SONGS | LONG).values()
             if q in f"{s['title']} {s['artist']} {s['title']}".casefold()]
    return rows(base, found or SONGS.values())


def player(base, video, visitor):
    def playability(status, reason):
        return {"playabilityStatus": {"status": status, "reason": reason}}

    if video == "agerestrict":
        return playability("LOGIN_REQUIRED", "Sign in to confirm your age")
    if video not in ALL:
        return playability("ERROR", "This video is unavailable")
    song = ALL[video]
    url = f"{base}/videoplayback?id={video}&v={visitor}"

    def fmt(itag, mime, bitrate, link, size=len(song["audio"])):
        return {"itag": itag, "mimeType": mime, "bitrate": bitrate,
                "contentLength": str(size),
                "approxDurationMs": str(song["seconds"] * 1000), "url": link}

    return {
        "playabilityStatus": {"status": "OK"},
        "videoDetails": {"videoId": video, "author": song["artist"], "lengthSeconds": str(song["seconds"]),
                         "title": f"{song['artist']} - {song['title']} (Official Video)"},
        "streamingData": {"expiresInSeconds": "21540", "hlsManifestUrl": f"{base}/hls/{video}/master.m3u8", "adaptiveFormats": [
            fmt(139, 'audio/mp4; codecs="mp4a.40.5"', 50000, url + "&itag=139"),
            fmt(140, 'audio/mp4; codecs="mp4a.40.2"', 130000, url),
            {**fmt(136, 'video/mp4; codecs="avc1.4D401F"', 900000, url + "&itag=136", len(VIDEO)), "width": 1280, "height": 720},
            {**fmt(137, 'video/mp4; codecs="avc1.640028"', 1900000, url + "&itag=137", len(VIDEO)), "width": 1920, "height": 1080},
            fmt(251, 'audio/webm; codecs="opus"', 140000, url + "&itag=251"),
        ]},
    }


class Handler(BaseHTTPRequestHandler):
    def record(self, visitor):
        with self.server.state.lock:
            self.server.state.log.append(f"{self.command} {self.path} {visitor}")

    def reply(self, body, kind="application/json", code=200, delay=0):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        try:
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            time.sleep(delay)
            self.wfile.write(body)
        except ConnectionError:
            pass  # the app cancelled the request

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            data = json.loads(raw or b"{}")
            visitor = data.get("context", {}).get("client", {}).get("visitorData", "")
        except (ValueError, AttributeError):
            return self.reply({}, code=400)
        self.record(visitor)
        base = f"http://localhost:{self.server.server_port}"
        path = urlsplit(self.path).path
        if path == "/youtubei/v1/visitor_id":
            with self.server.state.lock:
                self.server.state.visitors += 1
                new = f"v{self.server.state.visitors}"
            self.reply({"responseContext": {"visitorData": new}})
        elif path == "/youtubei/v1/player":
            self.reply(player(base, data.get("videoId"), visitor))
        elif path == "/youtubei/v1/next":
            self.reply(radio(base, data.get("videoId")))
        elif path == "/youtubei/v1/search":
            only = data.get("params")
            if str(only).startswith("EgeKAQQoA"):
                return self.reply(genre_lists(data.get("query", "")))
            self.reply(nest([found_artist(base)]) if only == ARTISTS_ONLY else found_album(base) if only == ALBUMS_ONLY else search(base, data.get("query", "")))
        elif path == "/youtubei/v1/browse" and data.get("browseId") == "UCmarlo":
            self.reply(artist_page(base))
        elif path == "/youtubei/v1/browse" and data.get("browseId") == "VL" + ALBUM[0]:
            self.reply(album(base))
        elif path == "/youtubei/v1/browse" and data.get("browseId") == "FEmusic_charts":
            self.reply(nest([{"navigationEndpoint": {"browseEndpoint": {"browseId": "VLchart"}}}]))
        elif path == "/youtubei/v1/browse" and data.get("browseId") == "VLchart":
            self.reply(rows(base, SONGS.values()))
        elif path == "/youtubei/v1/browse" and str(data.get("browseId")).startswith("VLRDCLAK5uy_"):
            self.reply(nest([{"musicPlaylistShelfRenderer": {"contents": rows(base, GENRE.values())}}]))
        elif path == "/youtubei/v1/browse" and data.get("browseId") == "VLPLroadsongs":
            self.reply(playlist(base, 1))
        elif path == "/youtubei/v1/browse" and data.get("continuation") == "page2":
            self.reply(playlist(base, 2))
        elif path == "/youtubei/v1/browse" and data.get("browseId") == "FEwhat_to_watch":
            self.reply(home()) if signed_in(self.headers) else self.reply({}, code=401)
        elif path == "/youtubei/v1/browse" and str(data.get("continuation")).startswith("feed"):
            self.reply(feed(data["continuation"][4:])) if signed_in(self.headers) else self.reply({}, code=401)
        else:
            self.reply({}, code=404)

    def do_GET(self):
        url = urlsplit(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/log":
            with self.server.state.lock:
                return self.reply(list(self.server.state.log))
        self.record(query.get("v", "-"))
        if url.path == "/api/get":
            found = lyrics(query)
            return self.reply(found[0]) if found else self.reply({"name": "TrackNotFound", "statusCode": 404}, code=404)
        if url.path == "/api/search":
            return self.reply(lyrics(query))
        if url.path.startswith("/embed/"):
            return self.reply(spotify(f"http://localhost:{self.server.server_port}", url.path.split("/")[2]), "text/html; charset=utf-8")
        if url.path == "/spotify.zip":
            return self.reply(EXPORT, "application/zip")
        if url.path == "/oembed":
            return self.reply({"title": "Tin Roof by Marlo & the Quiet", "author_name": "Marlo & the Quiet"})
        if url.path == "/login":
            return self.reply(f"""<html><meta name=viewport content="width=device-width"><h1>Test sign-in</h1>
                <button style="font-size:24px" onclick="document.cookie='SAPISID={KEY};path=/;max-age=99999';location='/'">Continue</button></html>""".encode(), "text/html")
        if url.path == "/":
            known = str(f"SAPISID={KEY}" in (self.headers.get("Cookie") or "")).lower()
            return self.reply(f"""<html><script>const c={{LOGGED_IN:{known},SESSION_INDEX:"0",INNERTUBE_CONTEXT:{{client:{{hl:"ru"}}}}}};
                window.ytcfg={{get:k=>c[k]}}</script>Home</html>""".encode(), "text/html")
        cover = re.fullmatch(r"/img/(\w+)\.jpg", url.path)
        if cover and cover[1] in ALL:
            self.reply(ALL[cover[1]]["cover"], "image/jpeg")
        elif (stream := re.fullmatch(r"/hls/(\w+)/(\w+)\.(m3u8|ts)", url.path)) and stream[1] in ALL:
            if stream[1] == "brokensong1" and int(query.get("n", 0)) >= 2:
                return self.send_error(404)
            if stream[3] == "ts":
                n = int(query.get("n", 0))
                return self.reply(later(["a"], "a", n, CHUNK) if stream[2] == "a" else later(["v0", "v1", "v2"], stream[2], n, 43), "video/mp2t")
            self.reply(hls(f"http://localhost:{self.server.server_port}", ALL[stream[1]], stream[2]).encode(), "application/vnd.apple.mpegurl")
        elif url.path == "/videoplayback" and query.get("id") in ALL:
            self.media(query)
        else:
            self.reply({}, code=404)

    def media(self, query):
        song = ALL[query["id"]]
        body = VIDEO if query.get("itag") in ("136", "137") else song["audio"]
        size = len(body)
        asked = re.fullmatch(r"(\d+)-(\d+)", query.get("range", ""))
        if not asked:
            return self.reply(b"", code=403)
        start, end = int(asked[1]), int(asked[2])
        number = re.fullmatch(r"v(\d+)", query.get("v", ""))
        capped = not number or int(number[1]) % 2 == 1
        if start > end or start >= size or (capped and end > CAP):
            return self.reply(b"", code=403)
        if song["id"] == "keepsong004" and (start, end) == (0, size - 1):
            with self.server.state.lock:
                first, self.server.state.failed_once = not self.server.state.failed_once, True
            if first:
                return self.reply(b"", code=403)
        self.reply(body[start:end + 1], "audio/mp4",
                   delay=DELAY if song["id"] == "keepsong007" else 0)


class Server(ThreadingHTTPServer):
    def server_bind(self):
        TCPServer.server_bind(self)  # skips HTTPServer's name lookup, slow on some Macs
        self.server_port = self.server_address[1]


class Server6(Server):
    address_family = socket.AF_INET6


def start(port):
    """Serves on 127.0.0.1 and ::1 in background threads; returns the servers."""
    servers = [Server(("127.0.0.1", port), Handler)]
    try:
        servers.append(Server6(("::1", servers[0].server_port), Handler))
    except OSError as e:
        print(f"no IPv6 loopback: {e}", flush=True)
    state = State()
    for s in servers:
        s.state = state
        threading.Thread(target=s.serve_forever, args=(0.05,), daemon=True).start()
    return servers


if __name__ == "__main__":
    args = argparse.ArgumentParser()
    args.add_argument("--port", type=int, default=8799)
    start(args.parse_args().port)
    print("stub ready", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass

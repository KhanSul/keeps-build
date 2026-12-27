import json
import time
import unittest
from urllib.error import HTTPError
from urllib.request import urlopen

import stub

stub.Handler.log_message = lambda *a: None  # keep the test output short


class StubTest(unittest.TestCase):
    def setUp(self):
        self.delay, stub.DELAY = stub.DELAY, 0
        self.servers = stub.start(0)
        self.port = self.servers[0].server_port
        self.base = f"http://127.0.0.1:{self.port}"

    def tearDown(self):
        stub.DELAY = self.delay
        for s in self.servers:
            s.shutdown()
            s.server_close()

    def post(self, name, visitor="", **body):
        body["context"] = {"client": {"clientName": "X", "visitorData": visitor}}
        with urlopen(f"{self.base}/youtubei/v1/{name}?prettyPrint=false",
                     json.dumps(body).encode(), timeout=10) as r:
            return json.load(r)

    def get(self, path):
        try:
            with urlopen(self.base + path, timeout=10) as r:
                return r.status, r.headers, r.read()
        except HTTPError as e:
            with e:
                return e.code, e.headers, e.read()

    def media(self, n, visitor, span):
        return self.get(f"/videoplayback?id=keepsong{n:03}&v={visitor}&range={span}")

    def find(self, node, key):
        if isinstance(node, dict):
            if key in node:
                yield node[key]
            node = list(node.values())
        if isinstance(node, list):
            for child in node:
                yield from self.find(child, key)

    def ids(self, reply):
        return [r["playlistItemData"]["videoId"]
                for r in self.find(reply, "musicResponsiveListItemRenderer")]

    def test_both_loopbacks(self):
        hosts = ["127.0.0.1", "localhost"] + (["[::1]"] if len(self.servers) == 2 else [])
        for host in hosts:
            with urlopen(f"http://{host}:{self.port}/log", timeout=10) as r:
                self.assertIsInstance(json.load(r), list)

    def test_visitors(self):
        got = [self.post("visitor_id")["responseContext"]["visitorData"] for _ in range(3)]
        self.assertEqual(got, ["v1", "v2", "v3"])

    def test_player(self):
        reply = self.post("player", "v2", videoId="keepsong006")
        self.assertEqual(reply["playabilityStatus"], {"status": "OK"})
        self.assertEqual(reply["videoDetails"]["title"], "Sable Coast - Undertow (Official Video)")
        self.assertEqual(reply["videoDetails"]["author"], "Sable Coast")
        formats = reply["streamingData"]["adaptiveFormats"]
        self.assertEqual([f["itag"] for f in formats], [139, 140, 136, 137, 251])
        self.assertEqual(formats[1]["url"],
                         f"http://localhost:{self.port}/videoplayback?id=keepsong006&v=v2")
        self.assertEqual(int(formats[1]["contentLength"]),
                         len(stub.SONGS["keepsong006"]["audio"]))

    def test_player_refusals(self):
        for video, status in (("agerestrict", "LOGIN_REQUIRED"), ("notavailabl", "ERROR")):
            reply = self.post("player", videoId=video)
            self.assertEqual(reply["playabilityStatus"]["status"], status)
            self.assertNotIn("streamingData", reply)

    def test_radio(self):
        reply = self.post("next", videoId="keepsong005", playlistId="RDAMVMkeepsong005")
        items = list(self.find(reply, "playlistPanelVideoRenderer"))
        self.assertEqual(len({i["videoId"] for i in items}), 10)
        self.assertEqual(items[0]["videoId"], "keepsong005")
        self.assertEqual([r["text"] for r in items[0]["longBylineText"]["runs"]],
                         ["Ines Okafor", " • ", "Tidewater", " • ", "2024"])

    def test_search(self):
        self.assertEqual(self.ids(self.post("search", query="undertow")), ["keepsong006"])
        self.assertEqual(self.ids(self.post("search", query="ines ok")),
                         ["keepsong001", "keepsong005"])
        self.assertEqual(self.ids(self.post("search", query="НОЧНОЙ")), ["keepsong004"])
        self.assertEqual(len(self.ids(self.post("search", query="zzz"))), 10)

    def test_charts(self):
        reply = self.post("browse", browseId="FEmusic_charts")
        self.assertIn("VLchart", list(self.find(reply, "browseId")))
        self.assertEqual(self.ids(self.post("browse", browseId="VLchart")), list(stub.SONGS))

    def test_playlist(self):
        self.assertEqual(self.ids(self.post("browse", browseId="VLPLroadsongs")) + self.ids(self.post("browse", continuation="page2")), stub.LIST)

    def test_spotify(self):
        page = self.get("/embed/playlist/x")[2].decode()
        self.assertIn("Spotify mix", page)
        self.assertEqual(page.count("entityType"), 4)
        for kind in ("playlist", "track"):
            page = self.get(f"/embed/{kind}/x")[2].decode()
            data = json.loads(page.split('type="application/json">')[1].split("</script>")[0])
            self.assertEqual(data["props"]["pageProps"]["state"]["data"]["entity"]["coverArt"]["sources"],
                             [{"url": f"http://localhost:{self.port}/img/keepsong002.jpg", "width": 640, "height": 640}])

    def test_spotify_export(self):
        status, headers, body = self.get("/spotify.zip")
        self.assertEqual((status, headers["Content-Type"]), (200, "application/zip"))
        self.assertEqual(body, (stub.FIXTURES / "spotify.zip").read_bytes())

    def test_home_needs_sign_in(self):
        with self.assertRaises(HTTPError) as e:
            self.post("browse", browseId="FEwhat_to_watch")
        e.exception.close()
        self.assertEqual(e.exception.code, 401)

    def test_covers(self):
        covers = [self.get(f"/img/{i}.jpg") for i in stub.SONGS]
        self.assertTrue(all(c[0] == 200 and c[2].startswith(b"\xff\xd8") for c in covers))
        self.assertEqual(len({c[2] for c in covers}), 8)

    def test_fixtures(self):
        for song in stub.SONGS.values():
            audio = song["audio"]
            self.assertGreater(len(audio), 200000)
            self.assertTrue(0 < audio.find(b"sidx") < audio.find(b"moof"))

    def test_ranges(self):
        audio = stub.SONGS["keepsong001"]["audio"]
        status, headers, body = self.media(1, "v2", "10-200009")
        self.assertEqual((status, headers["Content-Type"], headers["Content-Length"]),
                         (200, "audio/mp4", "200000"))
        self.assertEqual(body, audio[10:200010])
        self.assertEqual(self.get("/videoplayback?id=keepsong001&v=v2")[0], 403)

    def test_capped_visitor(self):
        self.assertEqual(self.media(1, "v1", "0-100000")[0], 200)
        self.assertEqual(self.media(1, "v1", "0-100001")[0], 403)
        self.assertEqual(self.media(1, "v2", "0-100001")[0], 200)

    def test_fourth_song_fails_once(self):
        whole = f"0-{len(stub.SONGS['keepsong004']['audio']) - 1}"
        self.assertEqual(self.media(4, "v2", "0-999")[0], 200)
        self.assertEqual(self.media(4, "v1", whole)[0], 403)
        self.assertEqual(self.media(4, "v2", whole)[0], 403)
        self.assertEqual(self.media(4, "v2", whole)[0], 200)

    def test_seventh_song_is_slow(self):
        stub.DELAY = self.delay
        started = time.monotonic()
        self.assertEqual(self.media(7, "v2", "0-9")[0], 200)
        self.assertGreaterEqual(time.monotonic() - started, 3.9)

    def test_lyrics(self):
        def ask(path):
            status, _, body = self.get("/api/" + path)
            return status, json.loads(body)

        status, found = ask("get?track_name=Harbour+Lights&artist_name=Ines+Okafor&duration=60")
        self.assertEqual((status, found["duration"]), (200, 60))
        self.assertIn("[00:01.00]", found["syncedLyrics"])
        self.assertIsNone(ask("get?track_name=Paper+Lanterns&artist_name=x")[1]["syncedLyrics"])
        self.assertTrue(ask("get?track_name=Undertow&artist_name=x")[1]["instrumental"])
        self.assertEqual(ask("get?track_name=Small+Hours&artist_name=x")[0], 404)
        self.assertEqual(ask("search?track_name=Small+Hours&artist_name=x"), (200, []))
        self.assertEqual(len(ask("search?q=Ines+Okafor+Harbour+Lights")[1]), 1)

    def test_log(self):
        self.post("search", "v9", query="x")
        self.media(1, "v2", "0-1")
        self.assertEqual(json.loads(self.get("/log")[2]), [
            "POST /youtubei/v1/search?prettyPrint=false v9",
            "GET /videoplayback?id=keepsong001&v=v2&range=0-1 v2"])


if __name__ == "__main__":
    unittest.main()

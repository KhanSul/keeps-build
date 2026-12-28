import SwiftUI
import WebKit
import CryptoKit
import Observation

/// The person's own YouTube account, used for one thing: reading what YouTube recommends to them.
///
/// Signing in happens on Google's own page. The session stays in this app's web storage on the iPhone.
/// Downloads never use it: they stay anonymous.
@MainActor @Observable
final class YouTubeAccount: NSObject, WKNavigationDelegate {
    static let shared = YouTubeAccount()
    struct Feed: Codable { var music: [Item] = []; var podcasts: [Item] = []; var parts: [String]? }

    private(set) var on = UserDefaults.standard.bool(forKey: "youtubeAccount") { didSet { UserDefaults.standard.set(on, forKey: "youtubeAccount") } }
    @ObservationIgnored private var loaded: CheckedContinuation<Bool, Never>?

    static var base: String {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["KEEPS_YT"] { return s }
        #endif
        return "https://www.youtube.com"
    }
    static var signIn: URL {
        base.hasPrefix("https") ? URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&hl=\(Locale.current.language.languageCode?.identifier ?? "en")&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26app%3Ddesktop%26next%3D%252F")! : URL(string: base + "/login")!
    }
    /// Google only shows its page to browsers it knows, so the web view gives the name of Safari, which is what draws it.
    static let phone = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    /// The full site, because the phone site answers in another format.
    private static let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    private static func cookies() async -> [HTTPCookie] {
        let host = URL(string: base)!.host()!.replacingOccurrences(of: "www.", with: "")
        return await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { $0.domain.hasSuffix(host) }
    }
    private static func key(_ all: [HTTPCookie]) -> String? { (all.first { $0.name == "SAPISID" } ?? all.first { $0.name == "__Secure-3PAPISID" })?.value }

    /// True once Google has handed YouTube a session.
    func check() async -> Bool {
        guard Self.key(await Self.cookies()) != nil else { return false }
        on = true; return true
    }

    func disconnect() async {
        on = false
        let store = WKWebsiteDataStore.default(), kinds = WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: kinds, modifiedSince: .distantPast)
    }

    /// The Music and Podcasts parts of the person's YouTube home page.
    func feed() async throws -> Feed {
        let conf = WKWebViewConfiguration()
        conf.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800), configuration: conf)
        web.customUserAgent = Self.desktop; web.navigationDelegate = self
        defer { web.navigationDelegate = nil; web.stopLoading() }
        let ok = await withCheckedContinuation { c in
            loaded = c
            web.load(URLRequest(url: URL(string: Self.base + "/")!, timeoutInterval: 30))
            Task { try? await Task.sleep(for: .seconds(40)); if web.navigationDelegate != nil { self.finish(false) } }
        }
        guard ok else { throw Trouble(text: "YouTube did not open. Check the connection and refresh.", offline: true) }
        guard let key = Self.key(await Self.cookies()) else { on = false; throw Trouble(text: "YouTube signed you out. Connect it again in Profile.", final: true) }
        // YouTube's own pages prove the session with this stamp: the time, the key and the site, hashed.
        let now = Int(Date().timeIntervalSince1970)
        let hash = Insecure.SHA1.hash(data: Data("\(now) \(key) \(Self.base)".utf8)).map { String(format: "%02x", $0) }.joined()
        let r = try? await web.callAsyncJavaScript(Self.script, arguments: ["auth": "SAPISIDHASH \(now)_\(hash)"], contentWorld: .page)
        guard let o = r as? [String: Any], let signed = o["signed"] as? Bool else { throw Trouble(text: "YouTube did not answer properly. Try Refresh.") }
        guard signed else { on = false; throw Trouble(text: "YouTube signed you out. Connect it again in Profile.", final: true) }
        func items(_ k: String) -> [Item] {
            (o[k] as? [[String: Any]] ?? []).compactMap { x in
                guard let v = x["id"] as? String, let t = x["title"] as? String else { return nil }
                let length = (x["length"] as? String ?? "").split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
                return YouTubeClient.tidy(Item(videoId: v, title: t, artist: x["by"] as? String ?? "", duration: length > 0 ? length : nil, art: "https://i.ytimg.com/vi/\(v)/mqdefault.jpg"))
            }
        }
        return Feed(music: items("music"), podcasts: items("podcasts"), parts: o["names"] as? [String])
    }

    private func finish(_ ok: Bool) { loaded?.resume(returning: ok); loaded = nil }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finish(true) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { finish(false) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { finish(false) }

    /// Runs inside YouTube's page. Asks for the home page in English, because its parts are only told apart by name.
    static let script = #"""
    const find = (k, o) => { const r = []; (function w(x) { if (Array.isArray(x)) x.forEach(w); else if (x && typeof x === 'object') for (const [a, b] of Object.entries(x)) { if (a === k) r.push(b); else w(b) } })(o); return r };
    const get = k => window.ytcfg && ytcfg.get ? ytcfg.get(k) : undefined;
    const context = JSON.parse(JSON.stringify(get('INNERTUBE_CONTEXT') || {})); context.client = context.client || {}; context.client.hl = 'en';
    const head = { 'Content-Type': 'application/json', 'X-Goog-AuthUser': String(get('SESSION_INDEX') || 0), 'X-Origin': location.origin };
    if (auth) head['Authorization'] = auth;
    if (get('DELEGATED_SESSION_ID')) head['X-Goog-PageId'] = get('DELEGATED_SESSION_ID');
    const ask = async b => { const r = await fetch('/youtubei/v1/browse?prettyPrint=false', { method: 'POST', credentials: 'include', headers: head, body: JSON.stringify({ context, ...b }) }); if (!r.ok) throw new Error('status ' + r.status); return r.json() };
    if (!get('LOGGED_IN') && auth) return { signed: false };
    const home = await ask({ browseId: 'FEwhat_to_watch' });
    const chips = {};
    for (const c of find('chipCloudChipRenderer', home)) { const t = c.text && (c.text.simpleText || (c.text.runs || []).map(r => r.text).join('')), k = find('continuationCommand', c)[0]; if (t && k) chips[t] = k.token }
    const part = async name => {
        if (!chips[name]) return [];
        const o = await ask({ continuation: chips[name] }), out = [];
        for (const v of find('lockupViewModel', o)) {
            const m = v.metadata && v.metadata.lockupMetadataViewModel, length = find('thumbnailBadgeViewModel', v.contentImage).map(b => b.text).find(t => /^[\d:]+$/.test(t || ''));
            if (v.contentType !== 'LOCKUP_CONTENT_TYPE_VIDEO' || !m || !length) continue;
            const by = find('metadataParts', m).flat().map(p => p.text && p.text.content).filter(Boolean)[0] || '';
            out.push({ id: v.contentId, title: m.title.content, by, length });
        }
        for (const v of find('videoRenderer', o)) {
            const text = x => x ? x.simpleText || (x.runs || []).map(r => r.text).join('') : '';
            if (v.videoId && v.lengthText) out.push({ id: v.videoId, title: text(v.title), by: text(v.shortBylineText), length: text(v.lengthText) });
        }
        return out;
    };
    return { signed: true, music: await part('Music'), podcasts: await part('Podcasts'), names: Object.keys(chips) };
    """#
}

/// Google's sign-in page. It closes by itself once YouTube knows the person.
struct SignInView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Web { dismiss() }.ignoresSafeArea(edges: .bottom)
                .navigationTitle("YouTube").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.font(.keeps(17, .medium)) } }
        }.interactiveDismissDisabled()
    }

    private struct Web: UIViewRepresentable {
        let done: () -> Void
        func makeCoordinator() -> Guide { Guide(done) }
        func makeUIView(context: Context) -> WKWebView {
            let w = WKWebView(); w.customUserAgent = YouTubeAccount.phone; w.navigationDelegate = context.coordinator
            w.allowsBackForwardNavigationGestures = true; w.scrollView.showsVerticalScrollIndicator = false; w.scrollView.showsHorizontalScrollIndicator = false
            w.load(URLRequest(url: YouTubeAccount.signIn)); return w
        }
        func updateUIView(_ w: WKWebView, context: Context) {}
    }

    @MainActor final class Guide: NSObject, WKNavigationDelegate {
        let done: () -> Void
        private var closed = false
        init(_ done: @escaping () -> Void) { self.done = done }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
            guard !closed, let u = w.url, u.host()?.hasSuffix("youtube.com") == true || u.host() == "localhost" else { return }
            Task { if await YouTubeAccount.shared.check(), !closed { closed = true; done() } }
        }
    }
}

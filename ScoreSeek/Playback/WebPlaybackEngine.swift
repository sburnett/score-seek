import AppKit
import Foundation
import Observation
import WebKit

struct WebTrackMetadata: Equatable {
    let videoID: String
    let title: String
    let artist: String
    let duration: Double
    let urlString: String
    let source: AudioSource
    let isPlaylistOrAlbum: Bool
}

struct ExtractedTrack: Equatable, Identifiable {
    var id: String { videoID }
    let videoID: String
    let title: String
    let durationSeconds: Double?
    let source: AudioSource
}

@Observable
@MainActor
final class WebPlaybackEngine: NSObject {
    enum EngineStatus: Equatable {
        case idle
        case loadingTrack(track: Track, pendingSeek: Double, shouldPlay: Bool)
        case ready
        case error(String)
    }

    static let youtubeMusicHomeURL = URL(string: "https://music.youtube.com")!
    static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    private static let scriptMessageHandlerName = "scoreSeek"
    private static let trackLoadTimeoutSeconds: UInt64 = 15

    // MARK: - Observable Playback State

    private(set) var status: EngineStatus = .idle
    private(set) var currentVideoID: String?
    private(set) var currentURL: URL?
    private(set) var currentTitle: String = ""
    private(set) var currentArtist: String = ""
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying: Bool = false
    private(set) var playbackRate: Double = 1.0
    private(set) var isAdPlaying: Bool = false
    private(set) var readyState: Int = 0
    private(set) var canGoBack: Bool = false
    private(set) var canGoForward: Bool = false

    /// Called when the currently playing video finishes or reaches near-end.
    var onTrackEnded: ((String) -> Void)?

    /// Controls whether the JS bridge pauses at near-end to suppress YouTube Music autoplay.
    var managedAutoAdvanceEnabled: Bool = false {
        didSet {
            guard oldValue != managedAutoAdvanceEnabled else { return }
            evaluateJS("window.__scoreSeek && window.__scoreSeek.setManagedAutoAdvance(\(managedAutoAdvanceEnabled ? "true" : "false"))")
        }
    }

    let webView: WKWebView

    @ObservationIgnored nonisolated(unsafe) private var loadTimeoutTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var appNapActivity: NSObjectProtocol?
    @ObservationIgnored private var navigationObservations: [NSKeyValueObservation] = []

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true

        let contentController = WKUserContentController()
        if let bridgeScript = Self.loadBridgeScript() {
            let userScript = WKUserScript(
                source: bridgeScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
            contentController.addUserScript(userScript)
        }
        configuration.userContentController = contentController

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 640), configuration: configuration)
        webView.customUserAgent = Self.safariUserAgent
        webView.allowsBackForwardNavigationGestures = true
        self.webView = webView

        super.init()

        let proxy = WeakScriptMessageHandler(target: self)
        contentController.add(proxy, name: Self.scriptMessageHandlerName)
        webView.navigationDelegate = self
        webView.uiDelegate = self

        navigationObservations = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] wv, _ in
                Task { @MainActor in self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] wv, _ in
                Task { @MainActor in self?.canGoForward = wv.canGoForward }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] wv, _ in
                Task { @MainActor in self?.currentURL = wv.url }
            }
        ]
    }

    deinit {
        loadTimeoutTask?.cancel()
        if let activity = appNapActivity {
            ProcessInfo.processInfo.endActivity(activity)
        }
    }

    // MARK: - Public Controls

    func openYouTubeMusicHome() {
        cancelPendingTrackLoad()
        status = .idle
        webView.load(URLRequest(url: Self.youtubeMusicHomeURL))
    }

    func navigate(to url: URL) {
        cancelPendingTrackLoad()
        webView.load(URLRequest(url: url))
    }

    func goBack() {
        webView.goBack()
    }

    func goForward() {
        webView.goForward()
    }

    func reload() {
        webView.reload()
    }

    func play() {
        evaluateJS("window.__scoreSeek && window.__scoreSeek.play()")
    }

    func pause() {
        evaluateJS("window.__scoreSeek && window.__scoreSeek.pause()")
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = target
        evaluateJS("window.__scoreSeek && window.__scoreSeek.seek(\(target))")
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func setPlaybackRate(_ rate: Double) {
        let clamped = max(0.25, min(rate, 2.0))
        playbackRate = clamped
        evaluateJS("window.__scoreSeek && window.__scoreSeek.setPlaybackRate(\(clamped))")
    }

    /// Loads a recording track and seeks to `seekTime`, preserving or applying `shouldPlay`.
    func loadTrack(_ track: Track, seekTo seekTime: Double = 0, shouldPlay: Bool) {
        let clampedSeek = max(0, seekTime)

        // Same-track fast path: zero reload, instant seek.
        if track.videoID == currentVideoID, !isAdPlaying, readyState >= 1 {
            cancelPendingTrackLoad()
            status = .ready
            seek(to: clampedSeek)
            setPlaybackRate(playbackRate)
            if shouldPlay {
                play()
            } else {
                pause()
            }
            return
        }

        // Cross-track path: navigate and wait for matching videoId + readyState >= 1.
        cancelPendingTrackLoad()
        status = .loadingTrack(track: track, pendingSeek: clampedSeek, shouldPlay: shouldPlay)
        currentTime = clampedSeek

        loadTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.trackLoadTimeoutSeconds * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if case .loadingTrack(let pendingTrack, _, _) = self.status, pendingTrack.id == track.id {
                self.status = .error("Timed out loading \"\(track.title)\". Open Web Player to check login or availability.")
            }
        }

        webView.load(URLRequest(url: track.watchURL))
    }

    func getCurrentMetadata() async -> WebTrackMetadata? {
        do {
            let result = try await webView.evaluateJavaScript("window.__scoreSeek && window.__scoreSeek.getMetadata()")
            guard let dict = result as? [String: Any] else { return nil }
            let videoID = dict["videoId"] as? String ?? ""
            let title = dict["title"] as? String ?? ""
            let artist = dict["artist"] as? String ?? ""
            let duration = (dict["duration"] as? NSNumber)?.doubleValue ?? 0
            let urlString = dict["url"] as? String ?? (webView.url?.absoluteString ?? "")
            let sourceRaw = dict["source"] as? String ?? "youtubeMusic"
            let source = AudioSource(rawValue: sourceRaw) ?? .youtubeMusic
            let isPlaylistOrAlbum = dict["isPlaylistOrAlbum"] as? Bool ?? false
            return WebTrackMetadata(
                videoID: videoID,
                title: title,
                artist: artist,
                duration: duration,
                urlString: urlString,
                source: source,
                isPlaylistOrAlbum: isPlaylistOrAlbum
            )
        } catch {
            return nil
        }
    }

    func extractPlaylistInfo() async -> (title: String, tracks: [ExtractedTrack]) {
        do {
            let result = try await webView.evaluateJavaScript("window.__scoreSeek && window.__scoreSeek.extractPlaylistInfo()")
            guard let dict = result as? [String: Any] else {
                return ("", await extractTrackList())
            }
            let title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTracks = dict["tracks"] as? [[String: Any]] ?? []
            let tracks: [ExtractedTrack] = rawTracks.compactMap { item in
                guard let videoID = item["videoId"] as? String, !videoID.isEmpty else { return nil }
                let trackTitle = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? videoID
                let durationSeconds = (item["durationSeconds"] as? NSNumber)?.doubleValue
                let sourceRaw = item["source"] as? String ?? "youtubeMusic"
                let source = AudioSource(rawValue: sourceRaw) ?? .youtubeMusic
                return ExtractedTrack(
                    videoID: videoID,
                    title: trackTitle,
                    durationSeconds: durationSeconds,
                    source: source
                )
            }
            return (title, tracks)
        } catch {
            return ("", await extractTrackList())
        }
    }

    func extractTrackList() async -> [ExtractedTrack] {
        do {
            let result = try await webView.evaluateJavaScript("window.__scoreSeek && window.__scoreSeek.extractTrackList()")
            guard let array = result as? [[String: Any]] else { return [] }
            return array.compactMap { item in
                guard let videoID = item["videoId"] as? String, !videoID.isEmpty else { return nil }
                let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? videoID
                let durationSeconds = (item["durationSeconds"] as? NSNumber)?.doubleValue
                let sourceRaw = item["source"] as? String ?? "youtubeMusic"
                let source = AudioSource(rawValue: sourceRaw) ?? .youtubeMusic
                return ExtractedTrack(
                    videoID: videoID,
                    title: title,
                    durationSeconds: durationSeconds,
                    source: source
                )
            }
        } catch {
            return []
        }
    }

    // MARK: - Private Helpers

    private func evaluateJS(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func cancelPendingTrackLoad() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
    }

    private func updateAppNapActivity(playing: Bool) {
        if playing {
            if appNapActivity == nil {
                appNapActivity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Audio playback in score-seek"
                )
            }
        } else if let activity = appNapActivity {
            ProcessInfo.processInfo.endActivity(activity)
            appNapActivity = nil
        }
    }

    fileprivate func handleBridgeMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let type = payload["type"] as? String
        else {
            return
        }

        switch type {
        case "playbackState":
            handlePlaybackState(payload)
        case "trackEnded":
            if let videoID = payload["videoId"] as? String, !videoID.isEmpty {
                onTrackEnded?(videoID)
            }
        default:
            break
        }
    }

    private func handlePlaybackState(_ payload: [String: Any]) {
        let videoID = (payload["videoId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let urlString = payload["url"] as? String
        let time = (payload["currentTime"] as? NSNumber)?.doubleValue ?? 0
        let dur = (payload["duration"] as? NSNumber)?.doubleValue ?? 0
        let paused = payload["paused"] as? Bool ?? true
        let rate = (payload["playbackRate"] as? NSNumber)?.doubleValue ?? 1.0
        let ready = (payload["readyState"] as? NSNumber)?.intValue ?? 0
        let ad = payload["isAd"] as? Bool ?? false
        let title = payload["title"] as? String ?? ""
        let artist = payload["artist"] as? String ?? ""

        currentVideoID = videoID
        if let urlString, let parsedURL = URL(string: urlString) {
            currentURL = parsedURL
        }
        currentTitle = title
        currentArtist = artist
        duration = dur
        isAdPlaying = ad
        readyState = ready

        let playing = !paused && ready >= 2
        if isPlaying != playing {
            isPlaying = playing
            updateAppNapActivity(playing: playing)
        }

        // Complete pending cross-track load once target video is ready and not an ad.
        if case .loadingTrack(let targetTrack, let pendingSeek, let shouldPlay) = status {
            if videoID == targetTrack.videoID, !ad, ready >= 1 {
                cancelPendingTrackLoad()
                status = .ready
                evaluateJS("window.__scoreSeek && window.__scoreSeek.setManagedAutoAdvance(\(managedAutoAdvanceEnabled ? "true" : "false"))")
                seek(to: pendingSeek)
                setPlaybackRate(playbackRate)
                if shouldPlay {
                    play()
                } else {
                    pause()
                }
                return
            }
            // While still waiting for target track to load, don't clobber pendingSeek UI readout.
            return
        }

        currentTime = time
        if abs(playbackRate - rate) > 0.01 {
            playbackRate = rate
        }
        if videoID != nil, ready >= 1, case .idle = status {
            status = .ready
        }
    }

    private static func loadBridgeScript() -> String? {
        guard let url = Bundle.main.url(forResource: "score-seek-bridge", withExtension: "js") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

// MARK: - WKNavigationDelegate & WKUIDelegate

extension WebPlaybackEngine: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        evaluateJS("window.__scoreSeek && window.__scoreSeek.setManagedAutoAdvance(\(managedAutoAdvanceEnabled ? "true" : "false"))")
        evaluateJS("window.__scoreSeek && window.__scoreSeek.pollNow()")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        if case .loadingTrack = status {
            cancelPendingTrackLoad()
            status = .error("Failed to load page: \(error.localizedDescription)")
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

// MARK: - Weak WKScriptMessageHandler Proxy

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WebPlaybackEngine?

    init(target: WebPlaybackEngine) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        Task { @MainActor [weak target] in
            target?.handleBridgeMessage(body)
        }
    }
}

import Foundation
import WebKit

struct ExtractedPlaylistResult: Equatable {
    let title: String
    let sourceURL: URL
    let tracks: [ExtractedTrack]
}

enum PlaylistExtractionError: LocalizedError {
    case noTracksFound
    case cancelled
    case navigationFailed(String)

    var errorDescription: String? {
        switch self {
        case .noTracksFound:
            return "No tracks could be extracted from that URL. You can open it in the Web Player drawer to inspect or sign in."
        case .cancelled:
            return "Extraction cancelled."
        case .navigationFailed(let message):
            return "Failed to load URL: \(message)"
        }
    }
}

/// Uses a dedicated ephemeral hidden `WKWebView` sharing `WKWebsiteDataStore.default()`
/// to extract single-track metadata or album/playlist track lists in the background
/// without interrupting the main player's playback.
@MainActor
final class PlaylistExtractor: NSObject {
    private var webView: WKWebView?
    private var finishContinuation: CheckedContinuation<Void, Error>?
    private var isCancelled = false

    func cancel() {
        isCancelled = true
        finishContinuation?.resume(throwing: PlaylistExtractionError.cancelled)
        finishContinuation = nil
        teardownWebView()
    }

    func extractPlaylist(from url: URL) async throws -> ExtractedPlaylistResult {
        isCancelled = false
        let wv = makeHiddenWebView()
        defer { teardownWebView() }

        try await loadAndWaitForNavigation(url: url, in: wv)

        // Poll for SPA hydration up to ~8 seconds, settling once track count stabilizes.
        var lastCount = 0
        var stablePolls = 0
        var latestTitle = ""
        var latestTracks: [ExtractedTrack] = []

        for _ in 0..<20 {
            if isCancelled || Task.isCancelled {
                throw PlaylistExtractionError.cancelled
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            if isCancelled || Task.isCancelled {
                throw PlaylistExtractionError.cancelled
            }

            if let info = await queryPlaylistInfo(in: wv) {
                latestTitle = info.title
                latestTracks = info.tracks
                if !info.tracks.isEmpty {
                    if info.tracks.count == lastCount {
                        stablePolls += 1
                        if stablePolls >= 2 {
                            break
                        }
                    } else {
                        lastCount = info.tracks.count
                        stablePolls = 0
                    }
                }
            }
        }

        guard !latestTracks.isEmpty else {
            throw PlaylistExtractionError.noTracksFound
        }

        return ExtractedPlaylistResult(
            title: latestTitle,
            sourceURL: url,
            tracks: latestTracks
        )
    }

    func resolveSingleTrack(parsed: ParsedYouTubeURL) async throws -> ExtractedTrack {
        guard let videoID = parsed.videoID else {
            throw PlaylistExtractionError.noTracksFound
        }
        isCancelled = false
        let wv = makeHiddenWebView()
        defer { teardownWebView() }

        try await loadAndWaitForNavigation(url: parsed.canonicalURL, in: wv)

        var resolvedTitle = ""
        var resolvedDuration: Double?

        for _ in 0..<12 {
            if isCancelled || Task.isCancelled {
                throw PlaylistExtractionError.cancelled
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            if isCancelled || Task.isCancelled {
                throw PlaylistExtractionError.cancelled
            }

            if let meta = await querySingleTrackMetadata(in: wv) {
                let candidateTitle = meta.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidateTitle.isEmpty,
                   candidateTitle.caseInsensitiveCompare("YouTube Music") != .orderedSame,
                   candidateTitle.caseInsensitiveCompare("YouTube") != .orderedSame {
                    resolvedTitle = candidateTitle
                }
                if meta.duration > 0 {
                    resolvedDuration = meta.duration
                }
                if !resolvedTitle.isEmpty && resolvedDuration != nil {
                    break
                }
            }
        }

        return ExtractedTrack(
            videoID: videoID,
            title: resolvedTitle.isEmpty ? videoID : resolvedTitle,
            durationSeconds: resolvedDuration,
            source: parsed.source
        )
    }

    // MARK: - Ephemeral WKWebView Helpers

    private func makeHiddenWebView() -> WKWebView {
        teardownWebView()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Prevent background audio from playing during metadata extraction.
        configuration.mediaTypesRequiringUserActionForPlayback = .all

        let contentController = WKUserContentController()
        if let bridgeURL = Bundle.main.url(forResource: "score-seek-bridge", withExtension: "js"),
           let bridgeSource = try? String(contentsOf: bridgeURL, encoding: .utf8) {
            let userScript = WKUserScript(
                source: bridgeSource,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
            contentController.addUserScript(userScript)
        }
        configuration.userContentController = contentController

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 900), configuration: configuration)
        wv.customUserAgent = WebPlaybackEngine.safariUserAgent
        wv.navigationDelegate = self
        self.webView = wv
        return wv
    }

    private func teardownWebView() {
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
    }

    private func loadAndWaitForNavigation(url: URL, in wv: WKWebView) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.finishContinuation = continuation
            wv.load(URLRequest(url: url))
        }
    }

    private func queryPlaylistInfo(in wv: WKWebView) async -> (title: String, tracks: [ExtractedTrack])? {
        guard let result = try? await wv.evaluateJavaScript("window.__scoreSeek && window.__scoreSeek.extractPlaylistInfo()"),
              let dict = result as? [String: Any]
        else { return nil }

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
    }

    private func querySingleTrackMetadata(in wv: WKWebView) async -> (title: String, duration: Double)? {
        guard let result = try? await wv.evaluateJavaScript("window.__scoreSeek && window.__scoreSeek.getMetadata()"),
              let dict = result as? [String: Any]
        else { return nil }
        let title = dict["title"] as? String ?? ""
        let duration = (dict["duration"] as? NSNumber)?.doubleValue ?? 0
        return (title, duration)
    }
}

extension PlaylistExtractor: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishContinuation?.resume()
        finishContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        finishContinuation?.resume(throwing: PlaylistExtractionError.navigationFailed(error.localizedDescription))
        finishContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        finishContinuation?.resume(throwing: PlaylistExtractionError.navigationFailed(error.localizedDescription))
        finishContinuation = nil
    }
}

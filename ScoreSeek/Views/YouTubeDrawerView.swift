import AppKit
import SwiftUI
import WebKit

/// Hosts the engine's single persistent WKWebView inside an NSView that stays attached
/// to the window hierarchy even when the drawer is collapsed.
struct PersistentWebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        attachWebView(to: container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if webView.superview !== nsView {
            attachWebView(to: nsView)
        }
    }

    private func attachWebView(to container: NSView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

struct YouTubeDrawerView: View {
    let engine: WebPlaybackEngine
    /// The drawer's width, or `nil` while it's collapsed.
    let openWidth: CGFloat?
    var statusMessage: String? = nil
    let onAddCurrentTrack: () -> Void
    let onAddCurrentPlaylist: () -> Void
    let onClose: () -> Void

    private var isOpen: Bool { openWidth != nil }

    var body: some View {
        VStack(spacing: 0) {
            if isOpen {
                drawerHeader
                if let statusMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.08))
                }
                Divider()
            }

            PersistentWebViewHost(webView: engine.webView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: openWidth ?? 1)
        .frame(maxHeight: isOpen ? .infinity : 1)
        .opacity(isOpen ? 1 : 0)
        .allowsHitTesting(isOpen)
        .accessibilityHidden(!isOpen)
        .clipped()
    }

    private var drawerHeader: some View {
        HStack(spacing: 6) {
            Button {
                engine.goBack()
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .disabled(!engine.canGoBack)
            .help("Back")

            Button {
                engine.goForward()
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .disabled(!engine.canGoForward)
            .help("Forward")

            Button {
                engine.openYouTubeMusicHome()
            } label: {
                Image(systemName: "house")
            }
            .buttonStyle(.borderless)
            .help("YouTube Music Home")

            Button {
                engine.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Reload")

            Text(engine.currentURL?.host ?? "music.youtube.com")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("+ Track", action: onAddCurrentTrack)
                .controlSize(.small)
                .help("Add currently playing or viewed track")

            Button("+ Album", action: onAddCurrentPlaylist)
                .controlSize(.small)
                .help("Import tracks from current album or playlist")

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Hide Web Player Drawer (W)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

import Foundation

struct ParsedYouTubeURL: Equatable {
    enum Kind: Equatable {
        case singleTrack
        case trackInPlaylist
        case playlist
        case album
    }

    let source: AudioSource
    let kind: Kind
    let videoID: String?
    let listID: String?
    let browseID: String?
    let originalURL: URL

    var canonicalURL: URL {
        switch kind {
        case .singleTrack:
            guard let videoID else { return originalURL }
            let host = source == .youtubeMusic ? "music.youtube.com" : "www.youtube.com"
            return URL(string: "https://\(host)/watch?v=\(videoID)") ?? originalURL
        case .trackInPlaylist:
            guard let videoID else { return originalURL }
            let host = source == .youtubeMusic ? "music.youtube.com" : "www.youtube.com"
            if let listID {
                return URL(string: "https://\(host)/watch?v=\(videoID)&list=\(listID)") ?? originalURL
            }
            return URL(string: "https://\(host)/watch?v=\(videoID)") ?? originalURL
        case .playlist:
            guard let listID else { return originalURL }
            let host = source == .youtubeMusic ? "music.youtube.com" : "www.youtube.com"
            return URL(string: "https://\(host)/playlist?list=\(listID)") ?? originalURL
        case .album:
            guard let browseID else { return originalURL }
            return URL(string: "https://music.youtube.com/browse/\(browseID)") ?? originalURL
        }
    }
}

enum URLParser {
    private static let validVideoIDRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{11}$")

    static func parse(_ rawString: String) -> ParsedYouTubeURL? {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let urlString: String
        if trimmed.contains("://") {
            urlString = trimmed
        } else {
            urlString = "https://\(trimmed)"
        }

        guard let url = URL(string: urlString),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased()
        else {
            return nil
        }

        let queryItems = components.queryItems ?? []
        let queryValue: (String) -> String? = { name in
            queryItems.first(where: { $0.name == name })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let pathComponents = components.path.split(separator: "/").map(String.init)

        // youtu.be/<VIDEO_ID>[?list=<LIST>]
        if host == "youtu.be" || host == "www.youtu.be" {
            guard let candidateID = pathComponents.first, isValidVideoID(candidateID) else {
                return nil
            }
            let listID = nonEmpty(queryValue("list"))
            return ParsedYouTubeURL(
                source: .youtube,
                kind: listID != nil ? .trackInPlaylist : .singleTrack,
                videoID: candidateID,
                listID: listID,
                browseID: nil,
                originalURL: url
            )
        }

        let source: AudioSource
        if host == "music.youtube.com" {
            source = .youtubeMusic
        } else if host == "www.youtube.com" || host == "youtube.com" || host == "m.youtube.com" {
            source = .youtube
        } else {
            return nil
        }

        let firstPath = pathComponents.first?.lowercased()

        // /watch?v=<ID>[&list=<LIST>]
        if firstPath == "watch" {
            guard let candidateID = queryValue("v"), isValidVideoID(candidateID) else {
                return nil
            }
            let listID = nonEmpty(queryValue("list"))
            return ParsedYouTubeURL(
                source: source,
                kind: listID != nil ? .trackInPlaylist : .singleTrack,
                videoID: candidateID,
                listID: listID,
                browseID: nil,
                originalURL: url
            )
        }

        // /playlist?list=<LIST>
        if firstPath == "playlist" {
            guard let listID = nonEmpty(queryValue("list")) else {
                return nil
            }
            return ParsedYouTubeURL(
                source: source,
                kind: .playlist,
                videoID: nil,
                listID: listID,
                browseID: nil,
                originalURL: url
            )
        }

        // music.youtube.com/browse/<BROWSE_ID>
        if source == .youtubeMusic, firstPath == "browse", pathComponents.count >= 2 {
            let browseID = pathComponents[1]
            guard !browseID.isEmpty else { return nil }
            return ParsedYouTubeURL(
                source: .youtubeMusic,
                kind: .album,
                videoID: nil,
                listID: nil,
                browseID: browseID,
                originalURL: url
            )
        }

        return nil
    }

    static func isValidVideoID(_ id: String) -> Bool {
        let range = NSRange(location: 0, length: id.utf16.count)
        return validVideoIDRegex.firstMatch(in: id, options: [], range: range) != nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

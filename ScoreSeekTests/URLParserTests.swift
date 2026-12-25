import XCTest
@testable import ScoreSeek

final class URLParserTests: XCTestCase {
    func testYouTubeMusicSingleTrack() {
        let parsed = URLParser.parse("https://music.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertEqual(parsed?.source, .youtubeMusic)
        XCTAssertEqual(parsed?.kind, .singleTrack)
        XCTAssertEqual(parsed?.videoID, "dQw4w9WgXcQ")
        XCTAssertNil(parsed?.listID)
        XCTAssertEqual(parsed?.canonicalURL.absoluteString, "https://music.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    func testYouTubeMusicTrackInPlaylist() {
        let parsed = URLParser.parse("https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=OLAK5uy_abc123")
        XCTAssertEqual(parsed?.source, .youtubeMusic)
        XCTAssertEqual(parsed?.kind, .trackInPlaylist)
        XCTAssertEqual(parsed?.videoID, "dQw4w9WgXcQ")
        XCTAssertEqual(parsed?.listID, "OLAK5uy_abc123")
    }

    func testYouTubeWatchURL() {
        let parsed = URLParser.parse("https://www.youtube.com/watch?v=abcDEF123_-")
        XCTAssertEqual(parsed?.source, .youtube)
        XCTAssertEqual(parsed?.kind, .singleTrack)
        XCTAssertEqual(parsed?.videoID, "abcDEF123_-")
    }

    func testYouTuBeShortURL() {
        let parsed = URLParser.parse("https://youtu.be/abcDEF123_-?list=PL999")
        XCTAssertEqual(parsed?.source, .youtube)
        XCTAssertEqual(parsed?.kind, .trackInPlaylist)
        XCTAssertEqual(parsed?.videoID, "abcDEF123_-")
        XCTAssertEqual(parsed?.listID, "PL999")
    }

    func testYouTubeMusicAlbumBrowseURL() {
        let parsed = URLParser.parse("https://music.youtube.com/browse/MPREb_123456")
        XCTAssertEqual(parsed?.source, .youtubeMusic)
        XCTAssertEqual(parsed?.kind, .album)
        XCTAssertEqual(parsed?.browseID, "MPREb_123456")
        XCTAssertNil(parsed?.videoID)
    }

    func testPlaylistURLs() {
        let ytm = URLParser.parse("https://music.youtube.com/playlist?list=PL12345")
        XCTAssertEqual(ytm?.source, .youtubeMusic)
        XCTAssertEqual(ytm?.kind, .playlist)
        XCTAssertEqual(ytm?.listID, "PL12345")

        let yt = URLParser.parse("https://www.youtube.com/playlist?list=PL67890")
        XCTAssertEqual(yt?.source, .youtube)
        XCTAssertEqual(yt?.kind, .playlist)
        XCTAssertEqual(yt?.listID, "PL67890")
    }

    func testRejectsMalformedAndUnsupportedURLs() {
        XCTAssertNil(URLParser.parse(""))
        XCTAssertNil(URLParser.parse("https://example.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(URLParser.parse("https://www.youtube.com/watch?v=short"))
        XCTAssertNil(URLParser.parse("https://music.youtube.com/playlist"))
    }
}

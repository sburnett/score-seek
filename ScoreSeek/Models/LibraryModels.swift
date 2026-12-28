import Foundation

struct LibraryIndex: Codable, Equatable {
    var schemaVersion: Int = 1
    var lastOpenedScoreID: UUID?
    var scores: [ScoreSummary] = []
}

struct ScoreSummary: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var composer: String?
    var recordingCount: Int
    var markerCount: Int
    var updatedAt: Date

    init(
        id: UUID,
        title: String,
        composer: String? = nil,
        recordingCount: Int = 0,
        markerCount: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.composer = composer
        self.recordingCount = recordingCount
        self.markerCount = markerCount
        self.updatedAt = updatedAt
    }

    init(score: Score) {
        self.id = score.id
        self.title = score.title
        self.composer = score.composer
        self.recordingCount = score.recordings.count
        self.markerCount = score.markers.count
        self.updatedAt = score.updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, composer, recordingCount, markerCount, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        composer = try container.decodeIfPresent(String.self, forKey: .composer)
        recordingCount = try container.decodeIfPresent(Int.self, forKey: .recordingCount) ?? 0
        markerCount = try container.decodeIfPresent(Int.self, forKey: .markerCount) ?? 0
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

struct Score: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var composer: String?
    var notes: String?
    var pdfReference: PDFFileReference
    var sections: [ScoreSection]
    var markers: [Marker]
    /// Places to practice. Unlike `markers`, these have no timestamps in recordings.
    var rehearsalMarkers: [RehearsalMarker]
    var recordings: [Recording]
    var viewState: ScoreViewState
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        composer: String? = nil,
        notes: String? = nil,
        pdfReference: PDFFileReference,
        sections: [ScoreSection] = [],
        markers: [Marker] = [],
        rehearsalMarkers: [RehearsalMarker] = [],
        recordings: [Recording] = [],
        viewState: ScoreViewState = ScoreViewState(),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.composer = composer
        self.notes = notes
        self.pdfReference = pdfReference
        self.sections = sections
        self.markers = markers
        self.rehearsalMarkers = rehearsalMarkers
        self.recordings = recordings
        self.viewState = viewState
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    static func compareMarkersByCoordinates<M: PositionedMarker>(_ lhs: M, _ rhs: M) -> Bool {
        if lhs.pageIndex != rhs.pageIndex {
            return lhs.pageIndex < rhs.pageIndex
        }
        if lhs.normalizedY != rhs.normalizedY {
            return lhs.normalizedY < rhs.normalizedY
        }
        if lhs.normalizedX != rhs.normalizedX {
            return lhs.normalizedX < rhs.normalizedX
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// Markers ordered strictly by page coordinates (page, top-to-bottom, left-to-right).
    var sortedMarkers: [Marker] {
        markers.sorted(by: Self.compareMarkersByCoordinates)
    }

    /// Rehearsal markers ordered by page coordinates (page, top-to-bottom, left-to-right).
    var sortedRehearsalMarkers: [RehearsalMarker] {
        rehearsalMarkers.sorted(by: Self.compareMarkersByCoordinates)
    }

    /// The label for a new rehearsal marker that isn't given one.
    var nextRehearsalLabel: String {
        "Practice \(rehearsalMarkers.count + 1)"
    }

    /// Markers ordered by timestamp in `recording` (track order, then playback time),
    /// falling back to page coordinates when timestamps aren't available.
    func sortedMarkers(for recording: Recording?) -> [Marker] {
        guard let recording else {
            return sortedMarkers
        }

        var trackOrder: [UUID: Int] = [:]
        trackOrder.reserveCapacity(recording.tracks.count)
        for (index, track) in recording.tracks.enumerated() where trackOrder[track.id] == nil {
            trackOrder[track.id] = index
        }

        var mapped: [(marker: Marker, trackIndex: Int, timeSeconds: Double)] = []
        var unmapped: [Marker] = []
        mapped.reserveCapacity(markers.count)
        unmapped.reserveCapacity(markers.count)

        for marker in markers {
            if let ts = recording.timestamps[marker.id],
               let trackIndex = trackOrder[ts.trackID] {
                mapped.append((marker, trackIndex, ts.timeSeconds))
            } else {
                unmapped.append(marker)
            }
        }

        mapped.sort { lhs, rhs in
            if lhs.trackIndex != rhs.trackIndex {
                return lhs.trackIndex < rhs.trackIndex
            }
            if lhs.timeSeconds != rhs.timeSeconds {
                return lhs.timeSeconds < rhs.timeSeconds
            }
            return Self.compareMarkersByCoordinates(lhs.marker, rhs.marker)
        }

        if unmapped.isEmpty {
            return mapped.map(\.marker)
        }

        unmapped.sort(by: Self.compareMarkersByCoordinates)

        if mapped.isEmpty {
            return unmapped
        }

        // Merge timestamp-ordered mapped markers with coordinate-ordered unmapped markers
        // using page coordinates so mapped markers strictly stay in timestamp order while
        // unmapped markers stay in coordinate order near their natural page position.
        var merged: [Marker] = []
        merged.reserveCapacity(mapped.count + unmapped.count)
        var mi = 0
        var ui = 0
        while mi < mapped.count && ui < unmapped.count {
            if Self.compareMarkersByCoordinates(mapped[mi].marker, unmapped[ui]) {
                merged.append(mapped[mi].marker)
                mi += 1
            } else {
                merged.append(unmapped[ui])
                ui += 1
            }
        }
        while mi < mapped.count {
            merged.append(mapped[mi].marker)
            mi += 1
        }
        while ui < unmapped.count {
            merged.append(unmapped[ui])
            ui += 1
        }
        return merged
    }
}

extension Score {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        composer = try container.decodeIfPresent(String.self, forKey: .composer)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        pdfReference = try container.decode(PDFFileReference.self, forKey: .pdfReference)
        sections = try container.decode([ScoreSection].self, forKey: .sections)
        markers = try container.decode([Marker].self, forKey: .markers)
        // Missing from scores saved before rehearsal markers existed.
        rehearsalMarkers = try container.decodeIfPresent([RehearsalMarker].self, forKey: .rehearsalMarkers) ?? []
        recordings = try container.decode([Recording].self, forKey: .recordings)
        viewState = try container.decode(ScoreViewState.self, forKey: .viewState)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

struct PDFFileReference: Codable, Equatable {
    /// Base64-encoded macOS URL bookmark data (tracks moves/renames on local volume).
    var bookmarkData: Data?
    /// Human-readable fallback path for cross-machine sync and recovery UI.
    var lastKnownPath: String
}

struct ScoreSection: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var sortOrder: Int

    init(id: UUID = UUID(), name: String, sortOrder: Int) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
    }
}

/// Marker dimensions as fractions of the page cropBox's width and height.
struct NormalizedSize: Codable, Equatable {
    var width: Double
    var height: Double
}

/// A rectangle on a PDF page, stored as a normalized center and size.
struct MarkerRegion: Equatable {
    var pageIndex: Int
    var normalizedX: Double
    var normalizedY: Double
    var size: NormalizedSize
}

/// Something drawn at a position on a page, which gives it a place in score order.
protocol PositionedMarker {
    var id: UUID { get }
    var label: String { get }
    var pageIndex: Int { get }
    var normalizedX: Double { get }
    var normalizedY: Double { get }
    /// `nil` means `CoordinateMath.defaultMarkerSize`.
    var storedSize: NormalizedSize? { get }
}

/// A place in the score to practice, independent of any recording. Coordinates work as in `Marker`.
struct RehearsalMarker: Codable, Identifiable, Equatable, PositionedMarker {
    let id: UUID
    var label: String
    var pageIndex: Int
    var normalizedX: Double
    var normalizedY: Double
    var size: NormalizedSize
    var notes: String?

    var storedSize: NormalizedSize? { size }

    init(id: UUID = UUID(), label: String, region: MarkerRegion, notes: String? = nil) {
        self.id = id
        self.label = label
        self.pageIndex = region.pageIndex
        self.normalizedX = min(max(region.normalizedX, 0), 1)
        self.normalizedY = min(max(region.normalizedY, 0), 1)
        self.size = region.size
        self.notes = notes
    }
}

struct Marker: Codable, Identifiable, Equatable, PositionedMarker {
    let id: UUID
    var label: String
    /// 0-indexed page number in the PDFDocument.
    var pageIndex: Int
    /// Center of the marker: normalized [0, 1] horizontal coordinate relative to page cropBox (left -> right).
    var normalizedX: Double
    /// Center of the marker: normalized [0, 1] vertical coordinate relative to page cropBox (top -> bottom).
    var normalizedY: Double
    /// `nil` for markers saved before rectangles existed; these use `CoordinateMath.defaultMarkerSize`.
    var size: NormalizedSize?
    var sectionID: UUID?
    var notes: String?

    var storedSize: NormalizedSize? { size }

    init(
        id: UUID = UUID(),
        label: String,
        pageIndex: Int,
        normalizedX: Double,
        normalizedY: Double,
        size: NormalizedSize? = nil,
        sectionID: UUID? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.label = label
        self.pageIndex = pageIndex
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
        self.size = size
        self.sectionID = sectionID
        self.notes = notes
    }
}

struct Recording: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var sourceURL: String?
    var tracks: [Track]
    /// Keyed by Marker.id (serialized as Marker.id.uuidString for human-readable JSON dictionaries).
    var timestamps: [UUID: MarkerTimestamp]

    init(
        id: UUID = UUID(),
        name: String,
        sourceURL: String? = nil,
        tracks: [Track] = [],
        timestamps: [UUID: MarkerTimestamp] = [:]
    ) {
        self.id = id
        self.name = name
        self.sourceURL = sourceURL
        self.tracks = tracks
        self.timestamps = timestamps
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, sourceURL, tracks, timestamps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        tracks = try container.decode([Track].self, forKey: .tracks)

        let rawMap = try container.decodeIfPresent([String: MarkerTimestamp].self, forKey: .timestamps) ?? [:]
        var decoded: [UUID: MarkerTimestamp] = [:]
        decoded.reserveCapacity(rawMap.count)
        for (key, value) in rawMap {
            if let uuid = UUID(uuidString: key) {
                decoded[uuid] = value
            }
        }
        timestamps = decoded
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encode(tracks, forKey: .tracks)

        let stringKeyed = Dictionary(uniqueKeysWithValues: timestamps.map { ($0.key.uuidString, $0.value) })
        try container.encode(stringKeyed, forKey: .timestamps)
    }
}

struct Track: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var title: String
    var videoID: String
    var source: AudioSource
    var durationSeconds: Double?

    init(
        id: UUID = UUID(),
        title: String,
        videoID: String,
        source: AudioSource,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.videoID = videoID
        self.source = source
        self.durationSeconds = durationSeconds
    }

    var watchURL: URL {
        switch source {
        case .youtubeMusic:
            return URL(string: "https://music.youtube.com/watch?v=\(videoID)")!
        case .youtube:
            return URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
        }
    }
}

enum AudioSource: String, Codable, Equatable, Hashable {
    case youtubeMusic
    case youtube

    var displayName: String {
        switch self {
        case .youtubeMusic: return "YouTube Music"
        case .youtube: return "YouTube"
        }
    }
}

struct MarkerTimestamp: Codable, Equatable {
    var trackID: UUID
    var timeSeconds: Double
}

struct ScoreViewState: Codable, Equatable {
    var zoomFactor: Double = 1.0
    var lastPageIndex: Int = 0
    var activeRecordingID: UUID?
}

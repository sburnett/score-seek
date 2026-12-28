import Foundation
import Observation

@Observable
@MainActor
final class LibraryStore {
    static let currentSchemaVersion = 1
    static let libraryFolderDefaultsKey = "ScoreSeek.libraryFolderPath"

    private(set) var libraryDirectory: URL
    private(set) var index: LibraryIndex = LibraryIndex()
    private(set) var activeScore: Score?
    private(set) var activePDFStatus: PDFResolutionResult?
    private(set) var lastErrorMessage: String?
    private(set) var canUndo: Bool = false
    private(set) var canRedo: Bool = false
    private(set) var undoActionName: String = ""
    private(set) var redoActionName: String = ""

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let debounceNanoseconds: UInt64
    @ObservationIgnored private var pendingScoreSaves: [UUID: Score] = [:]
    @ObservationIgnored private var indexNeedsSave: Bool = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private var indexURL: URL {
        libraryDirectory.appendingPathComponent("library.json")
    }

    private var scoresDirectoryURL: URL {
        libraryDirectory.appendingPathComponent("scores", isDirectory: true)
    }

    private func scoreURL(for id: UUID) -> URL {
        scoresDirectoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    static func standardDefaultLibraryDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("score-seek", isDirectory: true)
    }

    static func defaultLibraryDirectory(fileManager: FileManager = .default) -> URL {
        if let customPath = UserDefaults.standard.string(forKey: libraryFolderDefaultsKey),
           !customPath.isEmpty {
            return URL(fileURLWithPath: customPath, isDirectory: true)
        }
        return standardDefaultLibraryDirectory(fileManager: fileManager)
    }

    func copyLibraryContents(to destinationDirectory: URL) throws {
        flushPendingSaves()
        if !fileManager.fileExists(atPath: destinationDirectory.path) {
            try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        }
        let destIndex = destinationDirectory.appendingPathComponent("library.json")
        if fileManager.fileExists(atPath: indexURL.path), !fileManager.fileExists(atPath: destIndex.path) {
            try fileManager.copyItem(at: indexURL, to: destIndex)
        }
        let destScores = destinationDirectory.appendingPathComponent("scores", isDirectory: true)
        if fileManager.fileExists(atPath: scoresDirectoryURL.path), !fileManager.fileExists(atPath: destScores.path) {
            try fileManager.copyItem(at: scoresDirectoryURL, to: destScores)
        }
    }

    func resetLibraryDirectoryToDefault() {
        UserDefaults.standard.removeObject(forKey: Self.libraryFolderDefaultsKey)
        switchLibraryDirectory(to: Self.standardDefaultLibraryDirectory(fileManager: fileManager), persistPreference: false)
    }

    init(
        libraryDirectory: URL? = nil,
        fileManager: FileManager = .default,
        debounceMilliseconds: UInt64 = 300
    ) {
        self.fileManager = fileManager
        self.libraryDirectory = libraryDirectory ?? Self.defaultLibraryDirectory(fileManager: fileManager)
        self.debounceNanoseconds = debounceMilliseconds * 1_000_000
        self.undoManager.groupsByEvent = false
        loadLibrary()
    }

    // MARK: - Library Loading & Folder Switching

    func loadLibrary() {
        lastErrorMessage = nil
        do {
            try ensureDirectoriesExist()
            if fileManager.fileExists(atPath: indexURL.path) {
                let data = try Data(contentsOf: indexURL)
                var loaded = try Self.makeDecoder().decode(LibraryIndex.self, from: data)
                if loaded.schemaVersion < Self.currentSchemaVersion {
                    try backupBeforeMigration(fromVersion: loaded.schemaVersion)
                    loaded.schemaVersion = Self.currentSchemaVersion
                    index = loaded
                    try writeIndexImmediately()
                } else {
                    index = loaded
                }
            } else {
                index = LibraryIndex(schemaVersion: Self.currentSchemaVersion, lastOpenedScoreID: nil, scores: [])
                try writeIndexImmediately()
            }

            // Reopen last opened score if available, otherwise the most recently updated score.
            if let lastID = index.lastOpenedScoreID,
               index.scores.contains(where: { $0.id == lastID }) {
                openScore(id: lastID)
            } else if let first = sortedScoreSummaries.first {
                openScore(id: first.id)
            } else {
                activeScore = nil
                activePDFStatus = nil
            }
        } catch {
            lastErrorMessage = "Failed to load library: \(error.localizedDescription)"
        }
    }

    func switchLibraryDirectory(to newDirectory: URL, persistPreference: Bool = true) {
        flushPendingSaves()
        libraryDirectory = newDirectory
        if persistPreference {
            UserDefaults.standard.set(newDirectory.path, forKey: Self.libraryFolderDefaultsKey)
        }
        activeScore = nil
        activePDFStatus = nil
        loadLibrary()
    }

    var sortedScoreSummaries: [ScoreSummary] {
        index.scores.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    // MARK: - Score CRUD

    @discardableResult
    func importPDF(at url: URL) -> Score? {
        flushPendingSaves()
        let standardized = url.standardizedFileURL
        let title = standardized.deletingPathExtension().lastPathComponent
        let reference = PDFBookmarkResolver.createReference(for: standardized)

        let score = Score(
            title: title.isEmpty ? "Untitled Score" : title,
            pdfReference: reference
        )

        do {
            try ensureDirectoriesExist()
            try writeScoreImmediately(score)

            index.scores.removeAll { $0.id == score.id }
            index.scores.append(ScoreSummary(score: score))
            index.lastOpenedScoreID = score.id
            try writeIndexImmediately()

            activeScore = score
            activePDFStatus = .resolved(url: standardized, updatedReference: nil)
            resetUndoStack()
            lastErrorMessage = nil
            return score
        } catch {
            lastErrorMessage = "Failed to import PDF: \(error.localizedDescription)"
            return nil
        }
    }

    func openScore(id: UUID) {
        if activeScore?.id == id, activePDFStatus != nil {
            return
        }

        flushPendingSaves()

        do {
            let score = try readScore(id: id)
            var resolvedScore = score
            let resolution = PDFBookmarkResolver.resolve(score.pdfReference)

            if case .resolved(let url, let updatedRef) = resolution {
                if let updatedRef {
                    resolvedScore.pdfReference = updatedRef
                    resolvedScore.updatedAt = Date()
                    try writeScoreImmediately(resolvedScore)
                }
                activePDFStatus = .resolved(url: url, updatedReference: nil)
            } else {
                activePDFStatus = resolution
            }

            activeScore = resolvedScore
            resetUndoStack()
            if index.lastOpenedScoreID != id {
                index.lastOpenedScoreID = id
                scheduleSave()
            }
            updateSummaryInIndex(for: resolvedScore, touchSave: false)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Failed to open score: \(error.localizedDescription)"
        }
    }

    func relocateActivePDF(to newURL: URL) {
        guard var score = activeScore else { return }
        let standardized = newURL.standardizedFileURL
        score.pdfReference = PDFBookmarkResolver.createReference(for: standardized)
        score.updatedAt = Date()
        activeScore = score
        activePDFStatus = .resolved(url: standardized, updatedReference: nil)
        updateSummaryInIndex(for: score, touchSave: false)
        pendingScoreSaves[score.id] = score
        indexNeedsSave = true
        flushPendingSaves()
    }

    func updateActiveScore(_ mutate: (inout Score) -> Void, immediate: Bool = false) {
        guard var score = activeScore else { return }
        let previous = score
        mutate(&score)
        guard score != previous else { return }

        score.updatedAt = Date()
        activeScore = score
        updateSummaryInIndex(for: score, touchSave: false)
        pendingScoreSaves[score.id] = score
        indexNeedsSave = true

        if immediate {
            flushPendingSaves()
        } else {
            scheduleSave()
        }
    }

    // MARK: - Undoable Marker & Section Mutations

    private struct ScoreContentSnapshot: Equatable {
        let sections: [ScoreSection]
        let markers: [Marker]
        let rehearsalMarkers: [RehearsalMarker]
        let recordings: [Recording]
    }

    func performUndoableScoreEdit(actionName: String, _ mutate: (inout Score) -> Void) {
        guard let currentScore = activeScore else { return }
        let before = ScoreContentSnapshot(
            sections: currentScore.sections,
            markers: currentScore.markers,
            rehearsalMarkers: currentScore.rehearsalMarkers,
            recordings: currentScore.recordings
        )

        var updated = currentScore
        mutate(&updated)

        let after = ScoreContentSnapshot(
            sections: updated.sections,
            markers: updated.markers,
            rehearsalMarkers: updated.rehearsalMarkers,
            recordings: updated.recordings
        )
        guard before != after else { return }

        applySnapshot(after, forScoreID: currentScore.id, inverseSnapshot: before, actionName: actionName)
    }

    private func applySnapshot(
        _ target: ScoreContentSnapshot,
        forScoreID scoreID: UUID,
        inverseSnapshot: ScoreContentSnapshot,
        actionName: String
    ) {
        guard activeScore?.id == scoreID else { return }

        updateActiveScore({ score in
            score.sections = target.sections
            score.markers = target.markers
            score.rehearsalMarkers = target.rehearsalMarkers
            score.recordings = target.recordings
        }, immediate: false)

        let isTopLevelEdit = !undoManager.isUndoing && !undoManager.isRedoing
        if isTopLevelEdit {
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { store in
            store.applySnapshot(
                inverseSnapshot,
                forScoreID: scoreID,
                inverseSnapshot: target,
                actionName: actionName
            )
        }
        undoManager.setActionName(actionName)
        if isTopLevelEdit {
            undoManager.endUndoGrouping()
        }
        refreshUndoState()
    }

    func undo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
        refreshUndoState()
    }

    func redo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
        refreshUndoState()
    }

    private func resetUndoStack() {
        undoManager.removeAllActions()
        refreshUndoState()
    }

    private func refreshUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
        undoActionName = undoManager.undoActionName
        redoActionName = undoManager.redoActionName
    }

    @discardableResult
    func addMarker(
        label: String,
        pageIndex: Int,
        normalizedX: Double,
        normalizedY: Double,
        size: NormalizedSize? = nil,
        sectionID: UUID?,
        recordingID: UUID?,
        timestamp: MarkerTimestamp?
    ) -> Marker? {
        guard let score = activeScore else { return nil }
        let preceding = AutoLabeler.precedingMarker(
            in: score.markers,
            pageIndex: pageIndex,
            normalizedX: normalizedX,
            normalizedY: normalizedY
        )
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = trimmed.isEmpty
            ? AutoLabeler.nextLabel(after: preceding?.label, totalMarkerCount: score.markers.count)
            : trimmed

        let marker = Marker(
            label: resolvedLabel,
            pageIndex: pageIndex,
            normalizedX: min(max(normalizedX, 0), 1),
            normalizedY: min(max(normalizedY, 0), 1),
            size: size,
            sectionID: sectionID
        )

        performUndoableScoreEdit(actionName: "Add Marker") { s in
            s.markers.append(marker)
            if let recordingID,
               let timestamp,
               let idx = s.recordings.firstIndex(where: { $0.id == recordingID }) {
                s.recordings[idx].timestamps[marker.id] = timestamp
            }
        }
        return marker
    }

    func updateMarker(
        id: UUID,
        label: String? = nil,
        sectionID: UUID?? = nil,
        notes: String?? = nil
    ) {
        performUndoableScoreEdit(actionName: "Edit Marker") { score in
            guard let idx = score.markers.firstIndex(where: { $0.id == id }) else { return }
            if let label {
                let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    score.markers[idx].label = trimmed
                }
            }
            if let sectionID {
                score.markers[idx].sectionID = sectionID
            }
            if let notes {
                score.markers[idx].notes = notes
            }
        }
    }

    func setMarkerRegion(id: UUID, region: MarkerRegion, actionName: String) {
        performUndoableScoreEdit(actionName: actionName) { score in
            guard let idx = score.markers.firstIndex(where: { $0.id == id }) else { return }
            score.markers[idx].pageIndex = region.pageIndex
            score.markers[idx].normalizedX = min(max(region.normalizedX, 0), 1)
            score.markers[idx].normalizedY = min(max(region.normalizedY, 0), 1)
            score.markers[idx].size = region.size
        }
    }

    func setTimestamp(forMarkerID markerID: UUID, inRecordingID recordingID: UUID, timestamp: MarkerTimestamp, actionName: String = "Set Timestamp") {
        performUndoableScoreEdit(actionName: actionName) { score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == recordingID }) else { return }
            let clamped = MarkerTimestamp(trackID: timestamp.trackID, timeSeconds: max(0, timestamp.timeSeconds))
            score.recordings[idx].timestamps[markerID] = clamped
        }
    }

    func nudgeTimestamp(forMarkerID markerID: UUID, inRecordingID recordingID: UUID, deltaSeconds: Double) {
        performUndoableScoreEdit(actionName: "Nudge Timestamp") { score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == recordingID }),
                  var existing = score.recordings[idx].timestamps[markerID]
            else { return }
            existing.timeSeconds = max(0, existing.timeSeconds + deltaSeconds)
            score.recordings[idx].timestamps[markerID] = existing
        }
    }

    func clearTimestamp(forMarkerID markerID: UUID, inRecordingID recordingID: UUID) {
        performUndoableScoreEdit(actionName: "Clear Timestamp") { score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == recordingID }) else { return }
            score.recordings[idx].timestamps.removeValue(forKey: markerID)
        }
    }

    func deleteMarker(id: UUID) {
        performUndoableScoreEdit(actionName: "Delete Marker") { score in
            score.markers.removeAll { $0.id == id }
            for idx in score.recordings.indices {
                score.recordings[idx].timestamps.removeValue(forKey: id)
            }
        }
    }

    /// An empty label is replaced with a numbered one.
    @discardableResult
    func addRehearsalMarker(label: String, region: MarkerRegion, notes: String? = nil) -> RehearsalMarker? {
        guard let score = activeScore else { return nil }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = RehearsalMarker(
            label: trimmed.isEmpty ? "Practice \(score.rehearsalMarkers.count + 1)" : trimmed,
            region: region,
            notes: notes
        )
        performUndoableScoreEdit(actionName: "Add Rehearsal Marker") { score in
            score.rehearsalMarkers.append(marker)
        }
        return marker
    }

    /// Leaves the label alone if the new one is empty.
    func updateRehearsalMarker(id: UUID, label: String? = nil, notes: String?? = nil) {
        performUndoableScoreEdit(actionName: "Edit Rehearsal Marker") { score in
            guard let idx = score.rehearsalMarkers.firstIndex(where: { $0.id == id }) else { return }
            if let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                score.rehearsalMarkers[idx].label = trimmed
            }
            if let notes {
                score.rehearsalMarkers[idx].notes = notes
            }
        }
    }

    func setRehearsalMarkerRegion(id: UUID, region: MarkerRegion, actionName: String) {
        performUndoableScoreEdit(actionName: actionName) { score in
            guard let idx = score.rehearsalMarkers.firstIndex(where: { $0.id == id }) else { return }
            let existing = score.rehearsalMarkers[idx]
            score.rehearsalMarkers[idx] = RehearsalMarker(
                id: existing.id,
                label: existing.label,
                region: region,
                notes: existing.notes
            )
        }
    }

    func deleteRehearsalMarker(id: UUID) {
        performUndoableScoreEdit(actionName: "Delete Rehearsal Marker") { score in
            score.rehearsalMarkers.removeAll { $0.id == id }
        }
    }

    @discardableResult
    func addSection(name: String) -> ScoreSection? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let score = activeScore else { return nil }
        let nextOrder = (score.sections.map(\.sortOrder).max() ?? -1) + 1
        let section = ScoreSection(name: trimmed, sortOrder: nextOrder)
        performUndoableScoreEdit(actionName: "Add Section") { s in
            s.sections.append(section)
        }
        return section
    }

    func renameSection(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        performUndoableScoreEdit(actionName: "Rename Section") { score in
            guard let idx = score.sections.firstIndex(where: { $0.id == id }) else { return }
            score.sections[idx].name = trimmed
        }
    }

    func moveSection(id: UUID, direction: Int) {
        performUndoableScoreEdit(actionName: "Reorder Section") { score in
            var ordered = score.sections.sorted { $0.sortOrder < $1.sortOrder }
            guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return }
            let target = idx + direction
            guard target >= 0 && target < ordered.count else { return }
            ordered.swapAt(idx, target)
            for (newOrder, section) in ordered.enumerated() {
                if let origIdx = score.sections.firstIndex(where: { $0.id == section.id }) {
                    score.sections[origIdx].sortOrder = newOrder
                }
            }
        }
    }

    func deleteSection(id: UUID) {
        performUndoableScoreEdit(actionName: "Delete Section") { score in
            score.sections.removeAll { $0.id == id }
            for idx in score.markers.indices where score.markers[idx].sectionID == id {
                score.markers[idx].sectionID = nil
            }
        }
    }

    func updateActiveScoreViewState(_ mutate: (inout ScoreViewState) -> Void) {
        guard var score = activeScore else { return }
        let previousViewState = score.viewState
        mutate(&score.viewState)
        guard score.viewState != previousViewState else { return }

        activeScore = score
        pendingScoreSaves[score.id] = score
        scheduleSave()
    }

    func updateScoreMetadata(id: UUID, title: String, composer: String?, notes: String?) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        let cleanedComposer = composer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalComposer = (cleanedComposer?.isEmpty == false) ? cleanedComposer : nil
        let cleanedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalNotes = (cleanedNotes?.isEmpty == false) ? cleanedNotes : nil

        if activeScore?.id == id {
            updateActiveScore({ score in
                score.title = trimmedTitle
                score.composer = finalComposer
                score.notes = finalNotes
            }, immediate: true)
            return
        }

        do {
            var score = try readScore(id: id)
            score.title = trimmedTitle
            score.composer = finalComposer
            score.notes = finalNotes
            score.updatedAt = Date()
            try writeScoreImmediately(score)
            updateSummaryInIndex(for: score, touchSave: false)
            try writeIndexImmediately()
        } catch {
            lastErrorMessage = "Failed to update score: \(error.localizedDescription)"
        }
    }

    func deleteScore(id: UUID) {
        flushPendingSaves()
        pendingScoreSaves.removeValue(forKey: id)
        index.scores.removeAll { $0.id == id }

        let fileURL = scoreURL(for: id)
        if fileManager.fileExists(atPath: fileURL.path) {
            try? fileManager.removeItem(at: fileURL)
        }

        if activeScore?.id == id {
            activeScore = nil
            activePDFStatus = nil
            if let next = sortedScoreSummaries.first {
                index.lastOpenedScoreID = next.id
                openScore(id: next.id)
            } else {
                index.lastOpenedScoreID = nil
            }
        } else if index.lastOpenedScoreID == id {
            index.lastOpenedScoreID = activeScore?.id
        }

        do {
            try writeIndexImmediately()
        } catch {
            lastErrorMessage = "Failed to save library index: \(error.localizedDescription)"
        }
    }

    // MARK: - Debounced Persistence & Flush

    func flushPendingSaves() {
        saveTask?.cancel()
        saveTask = nil

        guard !pendingScoreSaves.isEmpty || indexNeedsSave else { return }

        do {
            try ensureDirectoriesExist()
            let scoresToWrite = pendingScoreSaves
            pendingScoreSaves.removeAll()
            for (_, score) in scoresToWrite {
                try writeScoreImmediately(score)
            }
            if indexNeedsSave {
                indexNeedsSave = false
                try writeIndexImmediately()
            }
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Failed to save changes: \(error.localizedDescription)"
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let delay = debounceNanoseconds
        saveTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self?.flushPendingSaves()
        }
    }

    private func updateSummaryInIndex(for score: Score, touchSave: Bool) {
        let summary = ScoreSummary(score: score)
        if let idx = index.scores.firstIndex(where: { $0.id == score.id }) {
            if index.scores[idx] != summary {
                index.scores[idx] = summary
                indexNeedsSave = true
            }
        } else {
            index.scores.append(summary)
            indexNeedsSave = true
        }
        if touchSave {
            scheduleSave()
        }
    }

    // MARK: - Disk I/O Helpers

    private func ensureDirectoriesExist() throws {
        if !fileManager.fileExists(atPath: libraryDirectory.path) {
            try fileManager.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: scoresDirectoryURL.path) {
            try fileManager.createDirectory(at: scoresDirectoryURL, withIntermediateDirectories: true)
        }
    }

    private func readScore(id: UUID) throws -> Score {
        if let pending = pendingScoreSaves[id] {
            return pending
        }
        let data = try Data(contentsOf: scoreURL(for: id))
        return try Self.makeDecoder().decode(Score.self, from: data)
    }

    private func writeScoreImmediately(_ score: Score) throws {
        let data = try Self.makeEncoder().encode(score)
        try data.write(to: scoreURL(for: score.id), options: .atomic)
    }

    private func writeIndexImmediately() throws {
        let data = try Self.makeEncoder().encode(index)
        try data.write(to: indexURL, options: .atomic)
    }

    private func backupBeforeMigration(fromVersion: Int) throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backupsRoot = libraryDirectory.appendingPathComponent("backups", isDirectory: true)
        let backupDest = backupsRoot.appendingPathComponent("v\(fromVersion)-\(stamp)", isDirectory: true)
        try fileManager.createDirectory(at: backupDest, withIntermediateDirectories: true)

        if fileManager.fileExists(atPath: indexURL.path) {
            try fileManager.copyItem(at: indexURL, to: backupDest.appendingPathComponent("library.json"))
        }
        if fileManager.fileExists(atPath: scoresDirectoryURL.path) {
            try fileManager.copyItem(at: scoresDirectoryURL, to: backupDest.appendingPathComponent("scores"))
        }
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

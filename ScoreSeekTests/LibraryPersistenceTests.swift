import Foundation
import PDFKit
import XCTest
@testable import ScoreSeek

@MainActor
final class LibraryPersistenceTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("score-seek-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeDummyPDF(named filename: String) throws -> URL {
        let url = tempRoot.appendingPathComponent(filename)
        let pdf = PDFDocument()
        let page = PDFPage()
        pdf.insert(page, at: 0)
        XCTAssertTrue(pdf.write(to: url))
        return url
    }

    func testImportPersistAndReloadScoreViewState() throws {
        let libraryDir = tempRoot.appendingPathComponent("library", isDirectory: true)
        let pdfURL = try makeDummyPDF(named: "Beethoven Symphony 3.pdf")

        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 50)
        let imported = try XCTUnwrap(store.importPDF(at: pdfURL))
        XCTAssertEqual(imported.title, "Beethoven Symphony 3")
        XCTAssertEqual(store.index.scores.count, 1)

        // Mutate view state and metadata, then flush.
        store.updateActiveScoreViewState { state in
            state.zoomFactor = 1.35
            state.lastPageIndex = 0
        }
        store.updateScoreMetadata(id: imported.id, title: "Eroica", composer: "Beethoven", notes: nil)
        store.flushPendingSaves()

        // Verify directory layout: library.json + scores/<uuid>.json.
        XCTAssertTrue(FileManager.default.fileExists(atPath: libraryDir.appendingPathComponent("library.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: libraryDir.appendingPathComponent("scores/\(imported.id.uuidString).json").path))

        // Reload in a brand new LibraryStore instance.
        let reloadedStore = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 50)
        XCTAssertEqual(reloadedStore.index.scores.count, 1)
        XCTAssertEqual(reloadedStore.activeScore?.id, imported.id)
        XCTAssertEqual(reloadedStore.activeScore?.title, "Eroica")
        XCTAssertEqual(reloadedStore.activeScore?.composer, "Beethoven")
        XCTAssertEqual(reloadedStore.activeScore?.viewState.zoomFactor ?? 0, 1.35, accuracy: 0.001)
    }

    func testLoadsScoreSavedWithRemovedDisplayMode() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-display-mode", isDirectory: true)
        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        let score = try XCTUnwrap(store.importPDF(at: try makeDummyPDF(named: "Spread.pdf")))
        store.updateActiveScoreViewState { $0.zoomFactor = 1.35 }
        store.flushPendingSaves()

        let scoreURL = libraryDir.appendingPathComponent("scores/\(score.id.uuidString).json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: scoreURL)) as? [String: Any])
        var viewState = try XCTUnwrap(json["viewState"] as? [String: Any])
        viewState["displayMode"] = "twoPageSpread"
        json["viewState"] = viewState
        try JSONSerialization.data(withJSONObject: json).write(to: scoreURL)

        let reloaded = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        XCTAssertEqual(reloaded.activeScore?.id, score.id)
        XCTAssertEqual(reloaded.activeScore?.viewState.zoomFactor ?? 0, 1.35, accuracy: 0.001)
    }

    func testBookmarkTracksRenamedPDFAndRelocatesWhenDeleted() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-bookmarks", isDirectory: true)
        let originalURL = try makeDummyPDF(named: "Original.pdf")
        let renamedURL = tempRoot.appendingPathComponent("Renamed.pdf")
        let replacementURL = try makeDummyPDF(named: "Replacement.pdf")

        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        let score = try XCTUnwrap(store.importPDF(at: originalURL))

        // Rename PDF on disk while preserving inode (macOS bookmark should still resolve).
        try FileManager.default.moveItem(at: originalURL, to: renamedURL)
        let afterRenameStore = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        if case .resolved(let resolvedURL, _) = afterRenameStore.activePDFStatus {
            XCTAssertEqual(resolvedURL.standardizedFileURL.path, renamedURL.standardizedFileURL.path)
        } else {
            XCTFail("Expected bookmark to resolve renamed PDF, got: \(String(describing: afterRenameStore.activePDFStatus))")
        }

        // Delete the renamed PDF — score should stay openable with .missing status.
        try FileManager.default.removeItem(at: renamedURL)
        let missingStore = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        XCTAssertEqual(missingStore.activeScore?.id, score.id)
        if case .missing = missingStore.activePDFStatus {
            // expected
        } else {
            XCTFail("Expected missing PDF status after removal")
        }

        // Relocate PDF to replacement file.
        missingStore.relocateActivePDF(to: replacementURL)
        if case .resolved(let relocatedURL, _) = missingStore.activePDFStatus {
            XCTAssertEqual(relocatedURL.standardizedFileURL.path, replacementURL.standardizedFileURL.path)
        } else {
            XCTFail("Expected relocated PDF to resolve cleanly")
        }
    }

    func testDeleteScoreDoesNotDeleteOriginalPDF() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-delete", isDirectory: true)
        let pdfURL = try makeDummyPDF(named: "KeepMe.pdf")

        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        let score = try XCTUnwrap(store.importPDF(at: pdfURL))
        store.deleteScore(id: score.id)

        XCTAssertTrue(store.index.scores.isEmpty)
        XCTAssertNil(store.activeScore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfURL.path))
    }

    func testMarkerAndSectionMutationsSupportUndoRedo() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-undo", isDirectory: true)
        let pdfURL = try makeDummyPDF(named: "UndoTest.pdf")

        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        _ = try XCTUnwrap(store.importPDF(at: pdfURL))

        let track = Track(title: "Mvt 1", videoID: "dQw4w9WgXcQ", source: .youtubeMusic)
        let recording = Recording(name: "Rec 1", tracks: [track])
        store.updateActiveScore({ $0.recordings = [recording] }, immediate: true)

        let section = try XCTUnwrap(store.addSection(name: "I. Allegro"))
        let marker = try XCTUnwrap(store.addMarker(
            label: "A",
            pageIndex: 0,
            normalizedX: 0.3,
            normalizedY: 0.4,
            sectionID: section.id,
            recordingID: recording.id,
            timestamp: MarkerTimestamp(trackID: track.id, timeSeconds: 12.0)
        ))
        XCTAssertEqual(store.activeScore?.markers.count, 1)
        XCTAssertEqual(store.activeScore?.recordings.first?.timestamps[marker.id]?.timeSeconds, 12.0)

        // Nudge timestamp +0.5s, then undo & redo.
        store.nudgeTimestamp(forMarkerID: marker.id, inRecordingID: recording.id, deltaSeconds: 0.5)
        XCTAssertEqual(store.activeScore?.recordings.first?.timestamps[marker.id]?.timeSeconds, 12.5)

        store.undo()
        XCTAssertEqual(store.activeScore?.recordings.first?.timestamps[marker.id]?.timeSeconds, 12.0)

        store.redo()
        XCTAssertEqual(store.activeScore?.recordings.first?.timestamps[marker.id]?.timeSeconds, 12.5)

        // Delete marker, verify timestamp also cleared, then undo restores both.
        store.deleteMarker(id: marker.id)
        XCTAssertTrue(store.activeScore?.markers.isEmpty == true)
        XCTAssertNil(store.activeScore?.recordings.first?.timestamps[marker.id])

        store.undo()
        XCTAssertEqual(store.activeScore?.markers.count, 1)
        XCTAssertEqual(store.activeScore?.recordings.first?.timestamps[marker.id]?.timeSeconds, 12.5)
    }

    func testMarkerRegionIsSavedAndResizeCanBeUndone() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-region", isDirectory: true)
        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        _ = try XCTUnwrap(store.importPDF(at: try makeDummyPDF(named: "Region.pdf")))
        let drawn = NormalizedSize(width: 0.05, height: 0.03)
        let marker = try XCTUnwrap(store.addMarker(
            label: "A",
            pageIndex: 0,
            normalizedX: 0.3,
            normalizedY: 0.4,
            size: drawn,
            sectionID: nil,
            recordingID: nil,
            timestamp: nil
        ))

        let resized = NormalizedSize(width: 0.1, height: 0.06)
        store.setMarkerRegion(
            id: marker.id,
            region: MarkerRegion(pageIndex: 0, normalizedX: 0.35, normalizedY: 0.42, size: resized),
            actionName: "Resize Marker"
        )
        XCTAssertEqual(store.activeScore?.markers.first?.size, resized)
        XCTAssertEqual(store.activeScore?.markers.first?.normalizedX, 0.35)

        store.undo()
        XCTAssertEqual(store.activeScore?.markers.first, marker)
        store.redo()
        store.flushPendingSaves()

        let reloaded = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        reloaded.openScore(id: try XCTUnwrap(store.activeScore?.id))
        XCTAssertEqual(reloaded.activeScore?.markers.first?.size, resized)
    }

    func testLoadsScoreSavedBeforeRehearsalMarkers() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-pre-rehearsal", isDirectory: true)
        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        let score = try XCTUnwrap(store.importPDF(at: try makeDummyPDF(named: "Old.pdf")))
        store.addMarker(
            label: "A",
            pageIndex: 0,
            normalizedX: 0.3,
            normalizedY: 0.4,
            sectionID: nil,
            recordingID: nil,
            timestamp: nil
        )
        store.flushPendingSaves()

        let scoreURL = libraryDir.appendingPathComponent("scores/\(score.id.uuidString).json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: scoreURL)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "rehearsalMarkers"))
        try JSONSerialization.data(withJSONObject: json).write(to: scoreURL)

        let reloaded = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        XCTAssertEqual(reloaded.activeScore?.id, score.id)
        XCTAssertEqual(reloaded.activeScore?.markers.map(\.label), ["A"])
        XCTAssertEqual(reloaded.activeScore?.rehearsalMarkers, [])
    }

    func testRehearsalMarkersAreSavedSeparatelyFromMarkers() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-rehearsal", isDirectory: true)
        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        _ = try XCTUnwrap(store.importPDF(at: try makeDummyPDF(named: "Rehearsal.pdf")))
        let size = NormalizedSize(width: 0.2, height: 0.05)
        let lower = try XCTUnwrap(store.addRehearsalMarker(
            label: " Tricky shift ",
            region: MarkerRegion(pageIndex: 0, normalizedX: 0.3, normalizedY: 0.8, size: size),
            notes: "Slowly"
        ))
        let upper = try XCTUnwrap(store.addRehearsalMarker(
            label: "  ",
            region: MarkerRegion(pageIndex: 0, normalizedX: 1.2, normalizedY: 0.1, size: size)
        ))
        XCTAssertEqual(lower.label, "Tricky shift")
        XCTAssertEqual(upper.label, "Practice 2")
        XCTAssertEqual(upper.normalizedX, 1)
        store.flushPendingSaves()

        let reloaded = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        XCTAssertEqual(reloaded.activeScore?.sortedRehearsalMarkers, [upper, lower])
        XCTAssertEqual(reloaded.activeScore?.markers, [])
        XCTAssertEqual(reloaded.index.scores.first?.markerCount, 0)
    }

    func testRehearsalMarkerEditsCanBeUndoneAndRedone() throws {
        let libraryDir = tempRoot.appendingPathComponent("library-rehearsal-undo", isDirectory: true)
        let store = LibraryStore(libraryDirectory: libraryDir, debounceMilliseconds: 0)
        _ = try XCTUnwrap(store.importPDF(at: try makeDummyPDF(named: "RehearsalUndo.pdf")))
        let size = NormalizedSize(width: 0.2, height: 0.05)
        let added = try XCTUnwrap(store.addRehearsalMarker(
            label: "Run",
            region: MarkerRegion(pageIndex: 0, normalizedX: 0.3, normalizedY: 0.4, size: size)
        ))

        store.updateRehearsalMarker(id: added.id, label: " ", notes: "Hands apart")
        let edited = try XCTUnwrap(store.activeScore?.rehearsalMarkers.first)
        XCTAssertEqual(edited.label, "Run")
        XCTAssertEqual(edited.notes, "Hands apart")

        let region = MarkerRegion(
            pageIndex: 0,
            normalizedX: 0.5,
            normalizedY: 0.6,
            size: NormalizedSize(width: 0.1, height: 0.1)
        )
        store.setRehearsalMarkerRegion(id: added.id, region: region, actionName: "Resize Rehearsal Marker")
        let resized = RehearsalMarker(id: added.id, label: "Run", region: region, notes: "Hands apart")
        XCTAssertEqual(store.activeScore?.rehearsalMarkers, [resized])

        store.deleteRehearsalMarker(id: added.id)
        XCTAssertEqual(store.activeScore?.rehearsalMarkers, [])

        for expected in [[resized], [edited], [added], []] {
            store.undo()
            XCTAssertEqual(store.activeScore?.rehearsalMarkers, expected)
        }
        for expected in [[added], [edited], [resized], []] {
            store.redo()
            XCTAssertEqual(store.activeScore?.rehearsalMarkers, expected)
        }
    }

    func testCopyAndSwitchLibraryDirectoryAndMigrationBackup() throws {
        let dirA = tempRoot.appendingPathComponent("library-A", isDirectory: true)
        let dirB = tempRoot.appendingPathComponent("library-B", isDirectory: true)
        let pdfURL = try makeDummyPDF(named: "SyncPiece.pdf")

        let store = LibraryStore(libraryDirectory: dirA, debounceMilliseconds: 0)
        let score = try XCTUnwrap(store.importPDF(at: pdfURL))
        _ = store.addMarker(
            label: "A",
            pageIndex: 0,
            normalizedX: 0.4,
            normalizedY: 0.5,
            sectionID: nil,
            recordingID: nil,
            timestamp: nil
        )
        store.flushPendingSaves()

        // Copy library A to folder B and switch to folder B.
        try store.copyLibraryContents(to: dirB)
        store.switchLibraryDirectory(to: dirB, persistPreference: false)
        XCTAssertEqual(store.libraryDirectory.standardizedFileURL, dirB.standardizedFileURL)
        XCTAssertEqual(store.index.scores.count, 1)
        XCTAssertEqual(store.activeScore?.id, score.id)
        XCTAssertEqual(store.activeScore?.markers.map(\.label), ["A"])

        // Simulate an older schemaVersion = 0 in library-B to verify backup creation on migration.
        let indexURL = dirB.appendingPathComponent("library.json")
        var oldIndex = try LibraryStore.makeDecoder().decode(LibraryIndex.self, from: Data(contentsOf: indexURL))
        oldIndex.schemaVersion = 0
        try LibraryStore.makeEncoder().encode(oldIndex).write(to: indexURL, options: .atomic)

        let migratedStore = LibraryStore(libraryDirectory: dirB, debounceMilliseconds: 0)
        XCTAssertEqual(migratedStore.index.schemaVersion, LibraryStore.currentSchemaVersion)

        let backupsDir = dirB.appendingPathComponent("backups", isDirectory: true)
        let backupContents = try FileManager.default.contentsOfDirectory(atPath: backupsDir.path)
        XCTAssertTrue(backupContents.contains(where: { $0.hasPrefix("v0-") }))
    }
}

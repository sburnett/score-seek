import AppKit
import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case markers = "Markers"
    /// Showing this tab is what turns on rehearsal mode.
    case rehearsal = "Rehearsal"
    case library = "Library"

    var id: String { rawValue }
}

struct SidebarView: View {
    @Bindable var libraryStore: LibraryStore
    @Binding var selectedTab: SidebarTab
    let width: CGFloat
    let activeRecording: Recording?
    let activeMarkerID: UUID?
    let canRestampCurrentTime: Bool
    let currentPlaybackSummary: () -> String?
    let markerSearchFocusTrigger: Int

    /// Moves keyboard focus to the score; returns `false` if there is none to focus.
    let onFocusScore: () -> Bool
    let onImportPDF: () -> Void
    let onSelectScore: (UUID) -> Void
    let onJumpToMarker: (Marker) -> Void
    let onRestampMarker: (UUID) -> Void
    let onNudgeMarker: (UUID, Double) -> Void
    let onSetExactMarkerTime: (UUID, Double) -> Void
    let onClearMarkerTimestamp: (UUID) -> Void
    let onDeleteMarker: (UUID) -> Void
    let onShowRehearsalMarker: (RehearsalMarker) -> Void

    @State private var librarySearchText: String = ""
    @State private var markerSearchText: String = ""
    @FocusState private var isMarkerSearchFocused: Bool

    @State private var collapsedSectionIDs: Set<UUID> = []
    @State private var isUnsectionedCollapsed: Bool = false

    @State private var editingScore: ScoreSummary?
    @State private var editTitle: String = ""
    @State private var editComposer: String = ""
    @State private var scorePendingDelete: ScoreSummary?

    @State private var showAddSectionSheet: Bool = false
    @State private var newSectionName: String = ""
    @State private var renamingSection: ScoreSection?
    @State private var renameSectionText: String = ""
    @State private var inspectingMarkerID: UUID?
    @State private var editingRehearsalMarker: RehearsalMarker?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar Section", selection: $selectedTab) {
                ForEach(SidebarTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)

            Divider()

            switch selectedTab {
            case .markers:
                markersPane
            case .rehearsal:
                rehearsalPane
            case .library:
                libraryPane
            }
        }
        .frame(width: width)
        .background(.background)
        .onChange(of: markerSearchFocusTrigger) { _, _ in
            selectedTab = .markers
            DispatchQueue.main.async {
                isMarkerSearchFocused = true
            }
        }
        .sheet(item: $editingScore) { summary in
            editScoreSheet(for: summary)
        }
        .sheet(isPresented: $showAddSectionSheet) {
            addSectionSheet
        }
        .sheet(item: $renamingSection) { section in
            renameSectionSheet(for: section)
        }
        .sheet(item: $editingRehearsalMarker) { marker in
            RehearsalMarkerEditorView(
                marker: marker,
                onSave: { label, notes in
                    libraryStore.updateRehearsalMarker(id: marker.id, label: label, notes: .some(notes))
                    editingRehearsalMarker = nil
                },
                onDelete: {
                    libraryStore.deleteRehearsalMarker(id: marker.id)
                    editingRehearsalMarker = nil
                },
                onCancel: { editingRehearsalMarker = nil }
            )
        }
        .sheet(item: Binding(
            get: { inspectingMarkerID.flatMap { id in libraryStore.activeScore?.markers.first(where: { $0.id == id }) } },
            set: { inspectingMarkerID = $0?.id }
        )) { marker in
            if let score = libraryStore.activeScore {
                MarkerInspectorPopoverView(
                    marker: marker,
                    sections: score.sections,
                    activeRecording: activeRecording,
                    currentTimestamp: activeRecording?.timestamps[marker.id],
                    canRestampCurrentTime: canRestampCurrentTime,
                    currentPlaybackSummary: currentPlaybackSummary,
                    onSaveLabelAndSection: { label, sectionID in
                        libraryStore.updateMarker(id: marker.id, label: label, sectionID: .some(sectionID))
                    },
                    onNudge: { delta in
                        onNudgeMarker(marker.id, delta)
                    },
                    onSetExactTime: { seconds in
                        onSetExactMarkerTime(marker.id, seconds)
                    },
                    onRestamp: {
                        onRestampMarker(marker.id)
                    },
                    onClearTimestamp: {
                        onClearMarkerTimestamp(marker.id)
                    },
                    onDelete: {
                        onDeleteMarker(marker.id)
                    },
                    onClose: {
                        inspectingMarkerID = nil
                    }
                )
            }
        }
        .alert(
            "Remove Score from Library?",
            isPresented: Binding(
                get: { scorePendingDelete != nil },
                set: { if !$0 { scorePendingDelete = nil } }
            ),
            presenting: scorePendingDelete
        ) { summary in
            Button("Remove", role: .destructive) {
                libraryStore.deleteScore(id: summary.id)
                scorePendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                scorePendingDelete = nil
            }
        } message: { summary in
            Text("This removes \"\(summary.title)\" and its markers/recordings from score-seek. Your original PDF file on disk will not be deleted.")
        }
    }

    // MARK: - Markers Tab (Central Marker List)

    /// Keeps the search text, so the filtered list stays put while shortcuts work again.
    private func leaveMarkerSearch() {
        if !onFocusScore() {
            isMarkerSearchFocused = false
        }
    }

    private var markersPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                TextField("Search markers…", text: $markerSearchText)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($isMarkerSearchFocused)
                    .onSubmit(leaveMarkerSearch)
                    .onExitCommand(perform: leaveMarkerSearch)
                if !markerSearchText.isEmpty {
                    Button {
                        markerSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04))

            Divider()

            if let score = libraryStore.activeScore {
                let orderedMarkers = filteredMarkers(in: score)
                if score.markers.isEmpty && score.sections.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bookmark")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                        Text("No markers yet")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("Option-click anywhere on the PDF (or press A to toggle Add Marker mode) to place a marker.")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
                } else if orderedMarkers.isEmpty && !markerSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(spacing: 6) {
                        Text("No matching markers")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    markerListContent(score: score, orderedMarkers: orderedMarkers)
                }

                Divider()

                HStack {
                    Button {
                        newSectionName = ""
                        showAddSectionSheet = true
                    } label: {
                        Label("Section", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)

                    Spacer()

                    Text("\(score.markers.count) marker\(score.markers.count == 1 ? "" : "s")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    Text("No score open")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Import PDF…", action: onImportPDF)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            }
        }
    }

    private func filteredMarkers(in score: Score) -> [Marker] {
        let query = markerSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = score.sortedMarkers(for: activeRecording)
        guard !query.isEmpty else { return sorted }
        let sectionNames = Dictionary(uniqueKeysWithValues: score.sections.map { ($0.id, $0.name) })
        return sorted.filter { marker in
            if marker.label.localizedCaseInsensitiveContains(query) { return true }
            if let sid = marker.sectionID, let sname = sectionNames[sid], sname.localizedCaseInsensitiveContains(query) {
                return true
            }
            if "p.\(marker.pageIndex + 1)".localizedCaseInsensitiveContains(query) { return true }
            return false
        }
    }

    @ViewBuilder
    private func markerListContent(score: Score, orderedMarkers: [Marker]) -> some View {
        let orderedSections = score.sections.sorted { $0.sortOrder < $1.sortOrder }
        let validSectionIDs = Set(orderedSections.map(\.id))

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if orderedSections.isEmpty {
                        ForEach(orderedMarkers) { marker in
                            markerRow(marker, score: score)
                                .id(marker.id)
                        }
                    } else {
                        let unsectioned = orderedMarkers.filter { marker in
                            guard let sid = marker.sectionID else { return true }
                            return !validSectionIDs.contains(sid)
                        }

                        if !unsectioned.isEmpty {
                            sectionHeaderRow(
                                title: "Unsectioned",
                                count: unsectioned.count,
                                isCollapsed: isUnsectionedCollapsed,
                                onToggle: { isUnsectionedCollapsed.toggle() }
                            )
                            if !isUnsectionedCollapsed {
                                ForEach(unsectioned) { marker in
                                    markerRow(marker, score: score)
                                        .padding(.leading, 8)
                                        .id(marker.id)
                                }
                            }
                        }

                        ForEach(Array(orderedSections.enumerated()), id: \.element.id) { idx, section in
                            let sectionMarkers = orderedMarkers.filter { $0.sectionID == section.id }
                            let isCollapsed = collapsedSectionIDs.contains(section.id)

                            sectionHeaderRow(
                                title: section.name,
                                count: sectionMarkers.count,
                                isCollapsed: isCollapsed,
                                onToggle: {
                                    if isCollapsed {
                                        collapsedSectionIDs.remove(section.id)
                                    } else {
                                        collapsedSectionIDs.insert(section.id)
                                    }
                                }
                            )
                            .contextMenu {
                                Button("Rename Section…") {
                                    renameSectionText = section.name
                                    renamingSection = section
                                }
                                if idx > 0 {
                                    Button("Move Up") {
                                        libraryStore.moveSection(id: section.id, direction: -1)
                                    }
                                }
                                if idx + 1 < orderedSections.count {
                                    Button("Move Down") {
                                        libraryStore.moveSection(id: section.id, direction: 1)
                                    }
                                }
                                Divider()
                                Button("Delete Section", role: .destructive) {
                                    libraryStore.deleteSection(id: section.id)
                                }
                            }

                            if !isCollapsed {
                                ForEach(sectionMarkers) { marker in
                                    markerRow(marker, score: score)
                                        .padding(.leading, 8)
                                        .id(marker.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .onChange(of: activeMarkerID) { _, newID in
                guard let newID else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    private func sectionHeaderRow(
        title: String,
        count: Int,
        isCollapsed: Bool,
        onToggle: @escaping () -> Void
    ) -> some View {
        Button(action: onToggle) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Marks the active row. In a baseline-aligned row, it is centered on the capital letters of body text.
    private var activeDot: some View {
        Circle()
            .fill(Color.accentColor)
            .frame(width: 6, height: 6)
            .alignmentGuide(.firstTextBaseline) { dimensions in
                dimensions[VerticalAlignment.center] + NSFont.preferredFont(forTextStyle: .body).capHeight / 2
            }
    }

    private func markerRow(_ marker: Marker, score: Score) -> some View {
        let timestamp = activeRecording?.timestamps[marker.id]
        let isActive = activeMarkerID == marker.id
        let trackBadge: String? = {
            guard let recording = activeRecording,
                  recording.tracks.count > 1,
                  let ts = timestamp,
                  let idx = recording.tracks.firstIndex(where: { $0.id == ts.trackID })
            else { return nil }
            return "T\(idx + 1)"
        }()

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            activeDot
                .opacity(isActive ? 1 : 0)

            MarkerLabelView(
                label: marker.label,
                appearance: MarkerAppearance(isMapped: timestamp != nil, isActive: isActive)
            )

            Text("p.\(marker.pageIndex + 1)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()

            Spacer(minLength: 4)

            if let trackBadge {
                Text(trackBadge)
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(.secondary)
            }

            if let ts = timestamp {
                Text(TimeFormatting.format(ts.timeSeconds))
                    .font(.callout.monospacedDigit())
                    .fixedSize()
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
            } else {
                Text("Unmapped")
                    .font(.subheadline)
                    .italic()
                    .fixedSize()
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isActive ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onJumpToMarker(marker)
        }
        .contextMenu {
            MarkerContextMenu(
                marker: marker,
                sections: score.sections,
                hasActiveRecording: activeRecording != nil,
                isMapped: timestamp != nil,
                canRestampCurrentTime: canRestampCurrentTime,
                onInspect: { inspectingMarkerID = marker.id },
                onSetSection: { libraryStore.updateMarker(id: marker.id, sectionID: .some($0)) },
                onNudge: { onNudgeMarker(marker.id, $0) },
                onRestamp: { onRestampMarker(marker.id) },
                onClearTimestamp: { onClearMarkerTimestamp(marker.id) },
                onDelete: { onDeleteMarker(marker.id) }
            )
            .equatable()
        }
    }

    // MARK: - Rehearsal Tab

    @ViewBuilder
    private var rehearsalPane: some View {
        if let score = libraryStore.activeScore {
            let markers = score.sortedRehearsalMarkers
            if markers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("Nothing to rehearse yet")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("While this tab is open, Option-drag over a passage on the PDF to mark it for practice.")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(markers) { marker in
                            rehearsalRow(marker)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
            }

            Divider()

            HStack {
                Spacer()
                Text("\(markers.count) to rehearse")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else {
            VStack(spacing: 8) {
                Text("No score open")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Import PDF…", action: onImportPDF)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        }
    }

    private func rehearsalRow(_ marker: RehearsalMarker) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                MarkerLabelView(label: marker.label, appearance: .rehearsal)
                Spacer(minLength: 4)
                Text("p.\(marker.pageIndex + 1)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let notes = marker.notes {
                Text(notes)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            onShowRehearsalMarker(marker)
        }
        .contextMenu {
            Button("Edit Rehearsal Marker…") {
                editingRehearsalMarker = marker
            }
            Divider()
            Button("Delete Rehearsal Marker", role: .destructive) {
                libraryStore.deleteRehearsalMarker(id: marker.id)
            }
        }
    }

    // MARK: - Library Tab

    private var filteredScores: [ScoreSummary] {
        let query = librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return libraryStore.sortedScoreSummaries }
        return libraryStore.sortedScoreSummaries.filter { summary in
            summary.title.localizedCaseInsensitiveContains(query) ||
            (summary.composer?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var libraryPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                TextField("Search library…", text: $librarySearchText)
                    .textFieldStyle(.plain)
                    .font(.body)
                if !librarySearchText.isEmpty {
                    Button {
                        librarySearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04))

            Divider()

            if filteredScores.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.richtext")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                    Text(libraryStore.index.scores.isEmpty ? "No scores yet" : "No matching scores")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    if libraryStore.index.scores.isEmpty {
                        Button("Import PDF…", action: onImportPDF)
                            .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                List {
                    ForEach(filteredScores) { summary in
                        scoreRow(summary)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onSelectScore(summary.id)
                            }
                            .contextMenu {
                                Button("Edit Details…") {
                                    beginEditing(summary)
                                }
                                Button("Reveal Library Folder in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([libraryStore.libraryDirectory])
                                }
                                Divider()
                                Button("Remove from Library…", role: .destructive) {
                                    scorePendingDelete = summary
                                }
                            }
                    }
                }
                .listStyle(.sidebar)
            }

            Divider()

            HStack {
                Button {
                    onImportPDF()
                } label: {
                    Label("Import PDF…", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                Spacer()
                Text("\(libraryStore.index.scores.count) score\(libraryStore.index.scores.count == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func scoreRow(_ summary: ScoreSummary) -> some View {
        let isActive = libraryStore.activeScore?.id == summary.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isActive {
                    activeDot
                }
                Text(summary.title)
                    .font(.body.weight(isActive ? .semibold : .regular))
                    .lineLimit(1)
            }

            if let composer = summary.composer, !composer.isEmpty {
                Text(composer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text("\(summary.recordingCount) rec • \(summary.markerCount) markers")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
    }

    // MARK: - Sheets

    private var addSectionSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Score Section")
                .font(.headline)

            TextField("e.g., I. Allegro con brio", text: $newSectionName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(commitAddSection)

            HStack {
                Spacer()
                Button("Cancel") {
                    showAddSectionSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Add", action: commitAddSection)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newSectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func commitAddSection() {
        let trimmed = newSectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        libraryStore.addSection(name: trimmed)
        showAddSectionSheet = false
    }

    private func renameSectionSheet(for section: ScoreSection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Section")
                .font(.headline)

            TextField("Section name", text: $renameSectionText)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    libraryStore.renameSection(id: section.id, name: renameSectionText)
                    renamingSection = nil
                }

            HStack {
                Spacer()
                Button("Cancel") {
                    renamingSection = nil
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    libraryStore.renameSection(id: section.id, name: renameSectionText)
                    renamingSection = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(renameSectionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func beginEditing(_ summary: ScoreSummary) {
        editTitle = summary.title
        editComposer = summary.composer ?? ""
        editingScore = summary
    }

    private func editScoreSheet(for summary: ScoreSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Score Details")
                .font(.headline)

            Form {
                TextField("Title", text: $editTitle)
                TextField("Composer", text: $editComposer)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") {
                    editingScore = nil
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    libraryStore.updateScoreMetadata(
                        id: summary.id,
                        title: editTitle,
                        composer: editComposer,
                        notes: nil
                    )
                    editingScore = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(editTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}

/// A marker row's context menu. Compared by the data it shows, because SwiftUI closes any open submenu
/// when it updates the menu, and the row itself is rebuilt whenever playback reaches another marker.
private struct MarkerContextMenu: View, Equatable {
    let marker: Marker
    let sections: [ScoreSection]
    let hasActiveRecording: Bool
    let isMapped: Bool
    let canRestampCurrentTime: Bool

    let onInspect: () -> Void
    let onSetSection: (UUID?) -> Void
    let onNudge: (Double) -> Void
    let onRestamp: () -> Void
    let onClearTimestamp: () -> Void
    let onDelete: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.marker == rhs.marker
            && lhs.sections == rhs.sections
            && lhs.hasActiveRecording == rhs.hasActiveRecording
            && lhs.isMapped == rhs.isMapped
            && lhs.canRestampCurrentTime == rhs.canRestampCurrentTime
    }

    var body: some View {
        Button("Edit / Inspect Marker…") {
            onInspect()
        }

        if !sections.isEmpty {
            Menu("Section") {
                Button {
                    onSetSection(nil)
                } label: {
                    if marker.sectionID == nil {
                        Label("None", systemImage: "checkmark")
                    } else {
                        Text("None")
                    }
                }
                Divider()
                ForEach(sections.sorted { $0.sortOrder < $1.sortOrder }) { section in
                    Button {
                        onSetSection(section.id)
                    } label: {
                        if marker.sectionID == section.id {
                            Label(section.name, systemImage: "checkmark")
                        } else {
                            Text(section.name)
                        }
                    }
                }
            }
        }

        if hasActiveRecording {
            Divider()

            if isMapped {
                Menu("Nudge Timestamp") {
                    Button("-1.0s") { onNudge(-1.0) }
                    Button("-0.5s") { onNudge(-0.5) }
                    Button("+0.5s") { onNudge(0.5) }
                    Button("+1.0s") { onNudge(1.0) }
                }
            }

            Button(isMapped ? "Re-stamp to Current Time" : "Bind to Current Time") {
                onRestamp()
            }
            .disabled(!canRestampCurrentTime)

            if isMapped {
                Button("Clear Timestamp (This Recording)") {
                    onClearTimestamp()
                }
            }
        }

        Divider()

        Button("Delete Marker", role: .destructive) {
            onDelete()
        }
    }
}

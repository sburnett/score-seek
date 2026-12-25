import SwiftUI

enum TimeFormatting {
    static func format(_ seconds: Double, includeTenths: Bool = false) -> String {
        guard seconds.isFinite && seconds >= 0 else {
            return includeTenths ? "0:00.0" : "0:00"
        }
        if includeTenths {
            let tenthsTotal = Int((seconds * 10.0).rounded())
            let tenths = tenthsTotal % 10
            let totalSeconds = tenthsTotal / 10
            let mins = totalSeconds / 60
            let secs = totalSeconds % 60
            return String(format: "%d:%02d.%d", mins, secs, tenths)
        } else {
            let total = Int(seconds.rounded(.down))
            return String(format: "%d:%02d", total / 60, total % 60)
        }
    }

    /// Parses `"m:ss"`, `"m:ss.d"`, `"h:mm:ss"`, or raw seconds (`"102.5"`).
    static func parse(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ":")
        switch parts.count {
        case 1:
            guard let val = Double(parts[0]), val.isFinite, val >= 0 else { return nil }
            return val
        case 2:
            guard let mins = Double(parts[0]),
                  let secs = Double(parts[1]),
                  mins >= 0, secs >= 0, secs < 60
            else { return nil }
            return mins * 60 + secs
        case 3:
            guard let hrs = Double(parts[0]),
                  let mins = Double(parts[1]),
                  let secs = Double(parts[2]),
                  hrs >= 0, mins >= 0, mins < 60, secs >= 0, secs < 60
            else { return nil }
            return hrs * 3600 + mins * 60 + secs
        default:
            return nil
        }
    }
}

// MARK: - Inline Naming Popover (Placed Marker)

struct MarkerNamingPopoverView: View {
    /// Text found in the PDF, prefilled for editing; empty if there was none.
    let initialLabel: String
    let suggestedLabel: String
    let sections: [ScoreSection]
    let initialSectionID: UUID?
    let capturedTimestampSummary: String?
    /// Shown when there is no captured timestamp.
    let unmappedReason: String
    let onCommit: (String, UUID?) -> Void
    let onCancel: () -> Void

    @State private var labelText: String
    @State private var selectedSectionID: UUID?
    @FocusState private var isLabelFocused: Bool

    init(
        initialLabel: String,
        suggestedLabel: String,
        sections: [ScoreSection],
        initialSectionID: UUID?,
        capturedTimestampSummary: String?,
        unmappedReason: String,
        onCommit: @escaping (String, UUID?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialLabel = initialLabel
        self.suggestedLabel = suggestedLabel
        self.sections = sections
        self.initialSectionID = initialSectionID
        self.capturedTimestampSummary = capturedTimestampSummary
        self.unmappedReason = unmappedReason
        self.onCommit = onCommit
        self.onCancel = onCancel
        _labelText = State(initialValue: initialLabel)
        _selectedSectionID = State(initialValue: initialSectionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Marker")
                .font(.headline)

            TextField(suggestedLabel, text: $labelText)
                .textFieldStyle(.roundedBorder)
                .focused($isLabelFocused)
                .onSubmit {
                    onCommit(labelText, selectedSectionID)
                }

            if !sections.isEmpty {
                Picker("Section", selection: $selectedSectionID) {
                    Text("None").tag(UUID?.none)
                    ForEach(sections.sorted { $0.sortOrder < $1.sortOrder }) { section in
                        Text(section.name).tag(UUID?.some(section.id))
                    }
                }
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Image(systemName: capturedTimestampSummary != nil ? "clock.fill" : "clock")
                    .font(.caption)
                    .foregroundStyle(capturedTimestampSummary != nil ? Color.accentColor : .secondary)
                Text(capturedTimestampSummary ?? "Unmapped (\(unmappedReason))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack {
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)

                Spacer()

                Button("Add") {
                    onCommit(labelText, selectedSectionID)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 240)
        .onAppear {
            DispatchQueue.main.async {
                isLabelFocused = true
            }
        }
    }
}

// MARK: - Marker Inspector Popover (Edit, Nudge, Re-stamp, Clear, Delete)

struct MarkerInspectorPopoverView: View {
    let marker: Marker
    let sections: [ScoreSection]
    let activeRecording: Recording?
    let currentTimestamp: MarkerTimestamp?
    let canRestampCurrentTime: Bool
    /// Read in `body` so only the inspector, not its presenter, updates as playback advances.
    let currentPlaybackSummary: () -> String?

    let onSaveLabelAndSection: (String, UUID?) -> Void
    let onNudge: (Double) -> Void
    let onSetExactTime: (Double) -> Void
    let onRestamp: () -> Void
    let onClearTimestamp: () -> Void
    let onDelete: () -> Void
    let onClose: () -> Void

    @State private var labelText: String
    @State private var selectedSectionID: UUID?
    @State private var timestampInput: String
    @State private var timestampError: String?

    init(
        marker: Marker,
        sections: [ScoreSection],
        activeRecording: Recording?,
        currentTimestamp: MarkerTimestamp?,
        canRestampCurrentTime: Bool,
        currentPlaybackSummary: @escaping () -> String?,
        onSaveLabelAndSection: @escaping (String, UUID?) -> Void,
        onNudge: @escaping (Double) -> Void,
        onSetExactTime: @escaping (Double) -> Void,
        onRestamp: @escaping () -> Void,
        onClearTimestamp: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.marker = marker
        self.sections = sections
        self.activeRecording = activeRecording
        self.currentTimestamp = currentTimestamp
        self.canRestampCurrentTime = canRestampCurrentTime
        self.currentPlaybackSummary = currentPlaybackSummary
        self.onSaveLabelAndSection = onSaveLabelAndSection
        self.onNudge = onNudge
        self.onSetExactTime = onSetExactTime
        self.onRestamp = onRestamp
        self.onClearTimestamp = onClearTimestamp
        self.onDelete = onDelete
        self.onClose = onClose
        _labelText = State(initialValue: marker.label)
        _selectedSectionID = State(initialValue: marker.sectionID)
        _timestampInput = State(initialValue: currentTimestamp.map { TimeFormatting.format($0.timeSeconds, includeTenths: true) } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Edit Marker")
                    .font(.headline)
                Spacer()
                Text("p.\(marker.pageIndex + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Label")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Marker label", text: $labelText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commitLabelAndSection)
            }

            if !sections.isEmpty {
                Picker("Section", selection: $selectedSectionID) {
                    Text("None").tag(UUID?.none)
                    ForEach(sections.sorted { $0.sortOrder < $1.sortOrder }) { section in
                        Text(section.name).tag(UUID?.some(section.id))
                    }
                }
                .controlSize(.small)
                .onChange(of: selectedSectionID) { _, newValue in
                    onSaveLabelAndSection(labelText, newValue)
                }
            }

            Divider()

            if let recording = activeRecording {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Timestamp (\(recording.name))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    if let ts = currentTimestamp {
                        if let trackIdx = recording.tracks.firstIndex(where: { $0.id == ts.trackID }),
                           recording.tracks.count > 1 {
                            Text("Track \(trackIdx + 1): \(recording.tracks[trackIdx].title)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            TextField("mm:ss.d", text: $timestampInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout.monospacedDigit())
                                .onSubmit(applyTimestampInput)

                            Button("Set", action: applyTimestampInput)
                                .controlSize(.small)
                        }

                        if let timestampError {
                            Text(timestampError)
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }

                        HStack(spacing: 4) {
                            nudgeButton("-1.0s", delta: -1.0)
                            nudgeButton("-0.5s", delta: -0.5)
                            nudgeButton("+0.5s", delta: 0.5)
                            nudgeButton("+1.0s", delta: 1.0)
                        }
                    } else {
                        Text("Not mapped in this recording.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 6) {
                        Button(currentTimestamp == nil ? "Bind Current Time" : "Re-stamp Now") {
                            onRestamp()
                            onClose()
                        }
                        .controlSize(.small)
                        .disabled(!canRestampCurrentTime)
                        .help(currentPlaybackSummary() ?? "Load a track in the active recording to stamp")

                        if currentTimestamp != nil {
                            Button("Clear") {
                                onClearTimestamp()
                                onClose()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button("Delete Marker", role: .destructive) {
                    onDelete()
                    onClose()
                }
                .controlSize(.small)

                Spacer()

                Button("Done") {
                    commitLabelAndSection()
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 275)
    }

    private func nudgeButton(_ title: String, delta: Double) -> some View {
        Button(title) {
            onNudge(delta)
            if let current = TimeFormatting.parse(timestampInput) {
                timestampInput = TimeFormatting.format(max(0, current + delta), includeTenths: true)
            }
        }
        .controlSize(.mini)
        .frame(maxWidth: .infinity)
    }

    private func commitLabelAndSection() {
        let trimmed = labelText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            onSaveLabelAndSection(trimmed, selectedSectionID)
        }
    }

    private func applyTimestampInput() {
        if let parsed = TimeFormatting.parse(timestampInput) {
            timestampError = nil
            onSetExactTime(parsed)
            timestampInput = TimeFormatting.format(parsed, includeTenths: true)
        } else {
            timestampError = "Enter mm:ss.d or seconds"
        }
    }
}

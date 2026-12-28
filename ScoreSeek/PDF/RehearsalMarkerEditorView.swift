import SwiftUI

/// Names a new rehearsal marker or edits an existing one.
struct RehearsalMarkerEditorView: View {
    let title: String
    let saveTitle: String
    /// Shown while the label is empty.
    let labelPrompt: String
    /// Called with `nil` notes if there are none.
    let onSave: (String, String?) -> Void
    let onDelete: (() -> Void)?
    let onCancel: () -> Void

    @State private var labelText: String
    @State private var notesText: String
    @FocusState private var isLabelFocused: Bool

    init(
        title: String,
        saveTitle: String,
        initialLabel: String,
        labelPrompt: String,
        initialNotes: String,
        onSave: @escaping (String, String?) -> Void,
        onDelete: (() -> Void)? = nil,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.saveTitle = saveTitle
        self.labelPrompt = labelPrompt
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _labelText = State(initialValue: initialLabel)
        _notesText = State(initialValue: initialNotes)
    }

    init(
        marker: RehearsalMarker,
        onSave: @escaping (String, String?) -> Void,
        onDelete: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.init(
            title: "Rehearsal Marker",
            saveTitle: "Save",
            initialLabel: marker.label,
            labelPrompt: marker.label,
            initialNotes: marker.notes ?? "",
            onSave: onSave,
            onDelete: onDelete,
            onCancel: onCancel
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            TextField(labelPrompt, text: $labelText)
                .textFieldStyle(.roundedBorder)
                .focused($isLabelFocused)
                .onSubmit(save)

            TextField("Notes (optional)", text: $notesText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
                .onSubmit(save)

            HStack {
                if let onDelete {
                    Button("Delete", role: .destructive, action: onDelete)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle, action: save)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 280)
        .onAppear {
            DispatchQueue.main.async {
                isLabelFocused = true
            }
        }
    }

    private func save() {
        let notes = notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(labelText, notes.isEmpty ? nil : notes)
    }
}

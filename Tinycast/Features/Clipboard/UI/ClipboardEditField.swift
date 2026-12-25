import SwiftUI

/// Edit Entry's fields; the caller reads the draft back once the dialog is saved.
@MainActor
@Observable
final class ClipEntryState {
    var draft: ClipEntryDraft

    init(draft: ClipEntryDraft) {
        self.draft = draft
    }
}

/// Name, then the text, then the Snippets checkbox: the order a ⇥ walks them.
struct ClipEntryFields: View {
    @Environment(\.metrics) private var metrics
    @Bindable var state: ClipEntryState

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.lg) {
            ClipNameTextField(name: $state.draft.name)
            if state.draft.text != nil {
                ScrollView {
                    // Code mode: smart quotes or autocorrect would corrupt a token or a link.
                    FormTextArea(
                        text: Binding(
                            get: { state.draft.text ?? "" }, set: { state.draft.text = $0 }),
                        selection: .constant(nil), focused: .constant(false),
                        minimumHeight: metrics.size.dialogTextHeight,
                        label: String(localized: "Clipboard entry"), isCode: true, moveFocus: { _ in }
                    )
                }
                .frame(height: metrics.size.dialogTextHeight)
                .background(
                    Theme.Colors.controlSurface,
                    in: RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous))
            }
            if state.draft.inSnippets != nil {
                Toggle(
                    "Show in Snippets",
                    isOn: Binding(
                        get: { state.draft.inSnippets ?? false },
                        set: { state.draft.inSnippets = $0 })
                )
                .toggleStyle(.checkbox)
                .font(metrics.typography.rowTitle)
            }
        }
    }
}

@MainActor
@Observable
final class ClipNameState {
    var name: String

    init(name: String) {
        self.name = name
    }
}

/// Rename's one line: ↵ saves, and an empty field removes the name.
struct ClipNameField: View {
    @Bindable var state: ClipNameState

    var body: some View {
        ClipNameTextField(name: $state.name)
    }
}

private struct ClipNameTextField: View {
    @Binding var name: String

    var body: some View {
        TextField("", text: $name, prompt: Text("Name"))
            .dialogTextField()
            .accessibilityLabel(Text("Name"))
    }
}

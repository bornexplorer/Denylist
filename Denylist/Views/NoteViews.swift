import SwiftUI

/// The small note icon shown on a domain or group row, only once it has a note. Hovering shows the note;
/// clicking opens the editor (see `noteEditor`). A note is added from the row's right-click menu.
struct NoteIcon: View {
    let title: String
    let note: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "note.text")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(note)
        .accessibilityLabel("Edit note for \(title)")
        .accessibilityValue(note)
    }
}

/// The items a row adds to its right-click menu: add or edit the note, and remove it when there is one.
struct NoteMenuItems: View {
    let note: String?
    let edit: () -> Void
    let remove: () -> Void

    private var hasNote: Bool { note?.isEmpty == false }

    var body: some View {
        Button(action: edit) {
            Label(hasNote ? "Edit Note…" : "Add Note…", systemImage: hasNote ? "pencil" : "note.text.badge.plus").labelStyle(.titleAndIcon)
        }
        if hasNote {
            Button(role: .destructive, action: remove) {
                Label("Remove Note", systemImage: "note.text.badge.minus").labelStyle(.titleAndIcon)
            }
        }
    }
}

extension View {
    /// Shows a small note editor (a popover on this view) while `isPresented` is true. The note is saved when
    /// the editor closes, whether by Done, Esc, or clicking away; empty text removes the note.
    func noteEditor(isPresented: Binding<Bool>, title: String, note: String?,
                    onSave: @escaping (String) -> Void) -> some View {
        modifier(NoteEditor(isPresented: isPresented, title: title, note: note, onSave: onSave))
    }
}

private struct NoteEditor: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let note: String?
    let onSave: (String) -> Void

    @State private var draft = ""
    @FocusState private var editorFocused: Bool

    private var hasNote: Bool { note?.isEmpty == false }

    func body(content: Content) -> some View {
        content
            .popover(isPresented: $isPresented, arrowEdge: .bottom) { editor }
            .onChange(of: isPresented) { _, presenting in
                if !presenting { onSave(draft) }
            }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Note for \(title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(draft.count)/\(NoteStore.maxLength)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                if hasNote {
                    Button {
                        draft = ""
                        isPresented = false
                    } label: {
                        // trash.fill is taller than the circle checkmark at the same size, so it is set a
                        // little smaller to match the checkmark's height.
                        Image(systemName: "trash.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.red)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove note")
                    .accessibilityLabel("Remove note")
                }
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        // Same fixed box as the trash icon, so the two centre on one line.
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Done (⌘Return)")
                .accessibilityLabel("Done")
            }

            TextEditor(text: $draft)
                .font(.body)
                .focused($editorFocused)
                .scrollContentBackground(.hidden)
                .padding(4)
                .frame(width: 260, height: 90)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                // Notes are short: stop typing at the limit.
                .onChange(of: draft) { _, text in
                    if text.count > NoteStore.maxLength { draft = String(text.prefix(NoteStore.maxLength)) }
                }
        }
        .padding(12)
        .onAppear {
            draft = note ?? ""
            editorFocused = true
        }
    }
}


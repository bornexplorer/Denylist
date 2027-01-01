import SwiftUI

/// The "Group" dropdown shared by Select and Add Domains: existing groups, then
/// (optionally) Remove from Group, then New Group… at the bottom.
struct GroupMenu: View {
    let groups: [DenylistGroup]
    var title = "Group"
    var showRemove = false
    let onPick: (DenylistGroup) -> Void
    var onRemove: (() -> Void)?
    let onNewGroup: () -> Void

    var body: some View {
        Menu {
            ForEach(groups) { group in
                Button(group.name) { onPick(group) }
            }
            if showRemove, let onRemove {
                Divider()
                Button("Remove from Group", action: onRemove)
            }
            Divider()
            Button("New Group…", action: onNewGroup)
        } label: {
            Label(title, systemImage: "folder")
        }
        .menuStyle(.button)
        .fixedSize()
    }
}

/// Inline "name your group" row that replaces a button row (alerts don't suit a popover).
struct GroupNamePrompt: View {
    @Binding var name: String
    let isBusy: Bool
    let onCreate: () -> Void
    let onCancel: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("New group name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(onCreate)
            if isBusy { ProgressView().controlSize(.small) }
            Button("Create", action: onCreate)
                .buttonStyle(.borderedProminent)
                .disabled(isBusy || name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", action: onCancel)
        }
        .onAppear { focused = true }
    }
}

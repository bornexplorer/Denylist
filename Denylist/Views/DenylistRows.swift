import SwiftUI

extension View {
    /// Shaded background for every other row (the first, third, ... one), so long lists are easy to follow.
    /// Drawn per row, not by the list itself, so no stripes fill the empty space below the last row.
    func zebraRow(_ index: Int) -> some View {
        listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 6)
                .fill(index.isMultiple(of: 2) ? Color.primary.opacity(0.07) : Color.clear)
                .padding(.horizontal, 4)
        )
    }
}

/// Tickbox shown at the front of rows in edit mode.
struct SelectionBox: View {
    enum State { case off, partial, on }
    let state: State

    var body: some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(state == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch state {
        case .off: "square"
        case .partial: "minus.square.fill"
        case .on: "checkmark.square.fill"
        }
    }
}

/// A group header row: chevron, name, summary, switch. Its domains are separate list rows shown by
/// the parent when expanded, so the List itself animates them in and out smoothly.
/// In edit mode it shows a tickbox instead of the switch.
struct GroupRow: View {
    let group: DenylistGroup
    let members: [DenylistEntry]
    let note: String?
    let onNoteChange: (String) -> Void
    let isExpanded: Bool
    let isSelecting: Bool
    let selectedIDs: Set<String>
    let onToggleExpanded: () -> Void
    let onSetActive: (Bool) -> Void
    let onUngroup: () -> Void
    /// Deletes the folder's domains (they go to the Trash); the parent asks first when confirmation is on.
    let onDelete: () -> Void
    let onSelectGroup: () -> Void
    /// Called with the domains dropped on this folder. Returns true if any were accepted.
    let onDropDomains: ([String]) -> Bool

    @State private var isDropTargeted = false
    @State private var isEditingNote = false

    private var activeCount: Int { members.filter(\.active).count }

    private var selectionState: SelectionBox.State {
        let selected = members.filter { selectedIDs.contains($0.id) }.count
        if selected == 0 { return .off }
        return selected == members.count ? .on : .partial
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if isSelecting {
                    SelectionBox(state: selectionState)
                }

                Button(action: onToggleExpanded) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isExpanded ? "Collapse \(group.name)" : "Expand \(group.name)")

                Image(systemName: "folder.fill")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 0) {
                    Text(group.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text("\(activeCount) of \(group.domains.count) blocked")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if !isSelecting {
                    if let note, !note.isEmpty {
                        NoteIcon(title: group.name, note: note) { isEditingNote = true }
                    }
                    Toggle("Block group", isOn: Binding(get: { activeCount == members.count && !members.isEmpty },
                                                        set: onSetActive))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("Turn \(group.domains.count == 1 ? "this domain" : "all \(group.domains.count) domains") on or off")
                        .accessibilityLabel("Block all domains in \(group.name)")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if isSelecting { onSelectGroup() } else { onToggleExpanded() }
            }
            .noteEditor(isPresented: $isEditingNote, title: group.name, note: note, onSave: onNoteChange)
            .contextMenu {
                NoteMenuItems(note: note, edit: { isEditingNote = true }, remove: { onNoteChange("") })
                Divider()
                Button(action: onUngroup) {
                    Label("Ungroup", systemImage: "folder.badge.minus").labelStyle(.titleAndIcon)
                }
                Divider()
                Button(role: .destructive, action: onDelete) {
                    Label("Delete Folder", systemImage: "trash").labelStyle(.titleAndIcon)
                }
            }
        }
        .padding(.vertical, 2)
        // Highlight the folder while a domain is dragged over it.
        .background(isDropTargeted ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .dropDestination(for: String.self) { domains, _ in
            onDropDomains(domains)
        } isTargeted: { isDropTargeted = $0 }
    }
}

/// One denylist row. Normal mode: domain and switch. Edit mode: tickbox and domain only.
struct EntryRow: View {
    let entry: DenylistEntry
    let note: String?
    let onNoteChange: (String) -> Void
    let isSelecting: Bool
    let isSelected: Bool
    let onToggle: (Bool) -> Void
    let onSelect: () -> Void
    /// Deletes the domain (it goes to the Trash); the parent asks first when confirmation is on.
    let onDelete: () -> Void

    @State private var isEditingNote = false

    var body: some View {
        HStack(spacing: 10) {
            if isSelecting {
                SelectionBox(state: isSelected ? .on : .off)
            }

            Text(entry.id)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(entry.active ? .primary : .secondary)
                .help(entry.id)

            Spacer(minLength: 8)

            if !isSelecting {
                if let note, !note.isEmpty {
                    NoteIcon(title: entry.id, note: note) { isEditingNote = true }
                }
                Toggle("Blocked", isOn: Binding(get: { entry.active }, set: onToggle))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(entry.active ? "Blocking. Click to disable." : "Disabled. Click to enable.")
                    .accessibilityLabel("Block \(entry.id)")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelecting { onSelect() }
        }
        .accessibilityAddTraits(isSelecting && isSelected ? .isSelected : [])
        .noteEditor(isPresented: $isEditingNote, title: entry.id, note: note, onSave: onNoteChange)
        .contextMenu {
            Button { Clipboard.copy(entry.id) } label: {
                Label("Copy Domain", systemImage: "doc.on.doc").labelStyle(.titleAndIcon)
            }
            NoteMenuItems(note: note, edit: { isEditingNote = true }, remove: { onNoteChange("") })
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash").labelStyle(.titleAndIcon)
            }
        }
        // Drag a domain onto a folder to move it there (not while ticking boxes in Edit mode).
        .draggable(isSelecting ? "" : entry.id)
    }
}

/// One deleted domain in the Trash. Restore and delete-now icons are always visible;
/// Edit mode adds a tickbox for bulk actions.
struct TrashRow: View {
    let item: DeletedDomain
    /// The domain's note, shown read-only so you remember why it was blocked.
    let note: String?
    let isSelecting: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onRestore: () -> Void
    let onDeleteNow: () -> Void
    /// How many days a deleted domain is kept, to count down the days left.
    let retentionDays: Int

    var body: some View {
        HStack(spacing: 10) {
            if isSelecting {
                SelectionBox(state: isSelected ? .on : .off)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(item.id)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    // A folder that was deleted along with its domains is shown here.
                    if item.groupName != nil {
                        Image(systemName: "folder.fill")
                            .accessibilityHidden(true)
                    }
                    Text(detail)
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                if let note, !note.isEmpty {
                    Label(note, systemImage: "note.text")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(note)
                }
            }
            Spacer(minLength: 8)

            Button(action: onRestore) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .help("Restore")
            .accessibilityLabel("Restore \(item.id)")

            Button(action: onDeleteNow) {
                Image(systemName: "trash")
                    .font(.title3)
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Delete now")
            .accessibilityLabel("Delete \(item.id) now")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelecting { onSelect() }
        }
        .accessibilityAddTraits(isSelecting && isSelected ? .isSelected : [])
        .contextMenu {
            Button { Clipboard.copy(item.id) } label: {
                Label("Copy Domain", systemImage: "doc.on.doc").labelStyle(.titleAndIcon)
            }
        }
    }

    /// "12 days left · from “LG”"
    private var detail: String {
        let days = max(RecentlyDeletedStore.daysLeft(for: item, retentionDays: retentionDays), 0)
        let remaining = days == 1 ? "1 day left" : "\(days) days left"
        if let group = item.groupName { return "\(remaining) · from “\(group)”" }
        return remaining
    }
}

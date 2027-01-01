import SwiftUI

/// "Deny List" tab. The list is the hero; everything else lives behind two bottom buttons.
///
/// - browse:    full-width search, the list, and a bottom bar with Trash / Edit / Add (+ refresh, logs).
///              The Trash button is always there; it is dimmed while the Trash is empty, and a domain
///              dragged onto it is deleted.
/// - select:    "Edit" mode. Rows turn into tickboxes; the bottom bar offers Delete / Enable / Disable / Group.
///              Deleted domains (here, from a row's right-click menu, or by dragging onto the Trash button)
///              move to the Trash for the period chosen in Settings.
/// - trash:     the list is replaced by the deleted domains under a large Back header; the bottom bar
///              offers only Edit.
/// - trashSelect: Edit inside the Trash: tick domains to Restore or Delete Now.
/// - add:       the list is replaced by a big input box; the bottom bar offers Add / Group.
/// - logs:      the list is replaced by the session activity log.
struct DenylistView: View {
    private enum Mode { case browse, select, trash, trashSelect, add, logs }

    let viewModel: DenylistViewModel
    @Bindable var preferences: AppPreferences
    let openSettings: () -> Void

    @State private var mode: Mode = .browse
    @State private var searchText = ""
    @State private var expandedGroups: Set<UUID> = []

    // Edit mode (tickboxes)
    @State private var selection: Set<String> = []
    @State private var showDeleteSelectionDialog = false
    // Delete from a row's right-click menu
    @State private var rowDeleteTargets: Set<String> = []
    @State private var rowDeleteTitle = ""
    @State private var showRowDeleteDialog = false
    @State private var isTrashTargeted = false

    // Trash
    @State private var purgeTargets: Set<String> = []
    @State private var showPurgeDialog = false

    // Add mode
    @State private var newDomains = ""
    @State private var isAdding = false

    // Inline "New Group…" name prompt (shared by select and add modes)
    @State private var showNamePrompt = false
    @State private var newGroupName = ""

    @FocusState private var searchFocused: Bool

    // MARK: Derived data

    private var query: String {
        searchText.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Groups with the members that match the search (empty query shows everything).
    /// Members keep the API order, with disabled ones last. Groups keep their creation order,
    /// except that groups with nothing blocking sink to the bottom.
    private var visibleGroups: [(group: DenylistGroup, members: [DenylistEntry])] {
        let matches: [(group: DenylistGroup, members: [DenylistEntry])] = viewModel.groups.groups.compactMap { group in
            let members = viewModel.entries(in: group)
            guard !query.isEmpty else { return (group, viewModel.ordered(members)) }
            if group.name.lowercased().contains(query)
                || viewModel.notes.matches(query, .group, for: group.id.uuidString) {
                return (group, viewModel.ordered(members))
            }
            let matching = members.filter { $0.id.contains(query) || viewModel.notes.matches(query, .deny, for: $0.id) }
            return matching.isEmpty ? nil : (group, viewModel.ordered(matching))
        }
        let blocking = matches.filter { $0.members.contains(where: viewModel.displayActive) }
        let idle = matches.filter { !$0.members.contains(where: viewModel.displayActive) }
        return blocking + idle
    }

    /// Ungrouped domains in the order NextDNS returned them, disabled ones last.
    private var visibleEntries: [DenylistEntry] {
        let ungrouped = viewModel.ungroupedEntries
        guard !query.isEmpty else { return viewModel.ordered(ungrouped) }
        return viewModel.ordered(ungrouped.filter {
            $0.id.contains(query) || viewModel.notes.matches(query, .deny, for: $0.id)
        })
    }

    /// Changes whenever rows reorder, so the list animates the move.
    private var orderKey: [String] {
        visibleGroups.flatMap { [$0.group.id.uuidString] + $0.members.map(\.id) } + visibleEntries.map(\.id)
    }

    /// Every domain currently shown (used by Select All).
    private var visibleDomainIDs: Set<String> {
        Set(visibleEntries.map(\.id)).union(visibleGroups.flatMap { $0.members.map(\.id) })
    }

    /// The selection, limited to domains that still exist.
    private var selectedDomains: Set<String> {
        selection.intersection(viewModel.entries.map(\.id))
    }

    private var selectedEntries: [DenylistEntry] {
        viewModel.entries.filter { selection.contains($0.id) }
    }

    private var anySelectedDisabled: Bool { selectedEntries.contains { !$0.active } }
    private var anySelectedActive: Bool { selectedEntries.contains { $0.active } }
    private var anySelectedGrouped: Bool {
        viewModel.groups.groups.contains { !selectedDomains.isDisjoint(with: $0.domains) }
    }

    private var hasNewDomainsText: Bool {
        !newDomains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// "1 day", "1 week" or "1 month", from Settings.
    private var retentionLabel: String { preferences.trashRetention.label }

    private var isTrash: Bool { mode == .trash || mode == .trashSelect }
    private var isSelecting: Bool { mode == .select || mode == .trashSelect }

    /// Trash items matching the search (all of them when not searching).
    private var visibleDeletedItems: [DeletedDomain] {
        let items = viewModel.recentlyDeleted.items
        guard !query.isEmpty else { return items }
        return items.filter { $0.id.contains(query) || viewModel.notes.matches(query, .deny, for: $0.id) }
    }

    /// The Trash selection, limited to domains still in the Trash.
    private var selectedDeletedIDs: Set<String> {
        selection.intersection(viewModel.recentlyDeleted.items.map(\.id))
    }

    // MARK: Body

    var body: some View {
        if !viewModel.settings.hasCredentials {
            ContentUnavailableView {
                Label("Not Configured", systemImage: "key")
            } description: {
                Text("Add your NextDNS Profile ID and API key in Settings.")
            } actions: {
                Button("Open Settings", action: openSettings)
            }
        } else {
            VStack(spacing: 10) {
                if mode != .add && mode != .logs {
                    searchField
                        .transition(.opacity)
                    TabDescription()
                }

                // Offline: a slim banner above the (saved) list instead of an error.
                if viewModel.isOffline && mode != .add && mode != .logs {
                    OfflineBanner(savedAt: viewModel.lastLoadedAt, isRetrying: viewModel.isLoading) {
                        Task { await viewModel.refresh() }
                    }
                    .transition(.opacity)
                }

                if let message = viewModel.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                content
                    .transition(.opacity)
                bottomBar
                    .transition(.opacity)
            }
            // Bar contents that appear with the selection / name prompt fade instead of popping.
            .animation(Self.uiAnimation, value: showNamePrompt)
            .animation(Self.uiAnimation, value: viewModel.isOffline)
            .animation(Self.uiAnimation, value: selectedDomains.isEmpty)
            // Esc with a search typed clears it and shows the full list again.
            .onKeyPress(.escape) {
                guard !searchText.isEmpty, mode != .add, mode != .logs else { return .ignored }
                searchText = ""
                return .handled
            }
            // ⌘F: jump to the search field (from the Add form or the activity log, back to the list first).
            .hiddenShortcut("Search", key: "f", action: focusSearch)
            .animation(Self.uiAnimation, value: selectedDeletedIDs.isEmpty)
            .animation(Self.uiAnimation, value: anySelectedDisabled)
            .animation(Self.uiAnimation, value: anySelectedActive)
            .task {
                // The app just loaded the list while showing its loading screen: don't fetch it twice.
                if viewModel.lastLoadedAt.map({ Date.now.timeIntervalSince($0) > 3 }) ?? true {
                    await viewModel.refresh()
                }
                searchFocused = true
            }
            // Nothing left in the Trash (restored or deleted): go back to the list.
            .onChange(of: viewModel.recentlyDeleted.items.isEmpty) { _, isEmpty in
                if isEmpty && isTrash { setMode(.browse) }
            }
            .confirmationDialog(
                "Delete \(selectedDomains.count == 1 ? "this domain" : "these \(selectedDomains.count) domains")?",
                isPresented: $showDeleteSelectionDialog,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive, action: deleteSelection)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Deleted domains stay in the Trash for \(retentionLabel).")
            }
            .confirmationDialog(
                rowDeleteTitle,
                isPresented: $showRowDeleteDialog,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) { deleteRowTargets() }
                Button("Cancel", role: .cancel) { rowDeleteTargets = [] }
            } message: {
                Text("Deleted domains stay in the Trash for \(retentionLabel).")
            }
            .confirmationDialog(
                "Permanently delete \(purgeTargets.count == 1 ? "this domain" : "these \(purgeTargets.count) domains")?",
                isPresented: $showPurgeDialog,
                titleVisibility: .visible
            ) {
                Button("Delete Now", role: .destructive) {
                    viewModel.deletePermanently(purgeTargets)
                    purgeTargets = []
                    selection = []
                }
                Button("Cancel", role: .cancel) { purgeTargets = [] }
            } message: {
                Text("You can’t undo this action.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .browse, .select:
            list
        case .trash, .trashSelect:
            trashList
        case .add:
            AddDomainsView(text: $newDomains)
        case .logs:
            LogView(logs: viewModel.logs) { setMode(.browse) }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch mode {
        case .browse, .trash, .logs: browseBar
        case .select: selectionBar
        case .trashSelect: trashSelectionBar
        case .add: addBar
        }
    }

    /// One calm, non-bouncy curve used for every UI change in this view.
    private static let uiAnimation = Animation.easeInOut(duration: 0.2)

    /// ⌘F. The search field isn't shown while adding or reading the log, so go back to the list first.
    private func focusSearch() {
        if mode == .add || mode == .logs {
            setMode(.browse)
            Task {
                try? await Task.sleep(for: .milliseconds(80)) // let the field appear before focusing it
                searchFocused = true
            }
        } else {
            searchFocused = true
        }
    }

    private func setMode(_ newMode: Mode) {
        withAnimation(Self.uiAnimation) {
            mode = newMode
            selection = []
            showNamePrompt = false
            newGroupName = ""
        }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(searchPlaceholder, text: $searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var searchPlaceholder: String {
        if isTrash { return "Search \(viewModel.recentlyDeleted.items.count) in Trash" }
        return viewModel.entries.isEmpty ? "Search Deny List"
                                         : "Search Deny List • \(countText(viewModel.entries.count, "domain"))"
    }

    // MARK: List

    /// Each visible row's place in the list (folders, their open domains, then loose domains), so the
    /// shading alternates down the whole list. Keys: "g:<folder id>" and "e:<domain>".
    private var zebraIndexes: [String: Int] {
        var indexes: [String: Int] = [:]
        func next(_ key: String) { indexes[key] = indexes.count }
        for item in visibleGroups {
            next("g:\(item.group.id)")
            if !query.isEmpty || expandedGroups.contains(item.group.id) {
                for entry in item.members { next("e:\(entry.id)") }
            }
        }
        for entry in visibleEntries { next("e:\(entry.id)") }
        return indexes
    }

    private var list: some View {
        let zebra = zebraIndexes
        return List {
            ForEach(visibleGroups, id: \.group.id) { item in
                GroupRow(
                    group: item.group,
                    members: item.members,
                    note: viewModel.notes.note(.group, for: item.group.id.uuidString),
                    onNoteChange: { viewModel.notes.setNote($0, .group, for: item.group.id.uuidString) },
                    isExpanded: !query.isEmpty || expandedGroups.contains(item.group.id),
                    isSelecting: isSelecting,
                    selectedIDs: selection,
                    onToggleExpanded: { toggleExpanded(item.group) },
                    onSetActive: { value in Task { await viewModel.setActive(value, for: item.group) } },
                    onUngroup: { viewModel.ungroup(item.group) },
                    onDelete: { requestRowDelete(item.members.map(\.id), title: "Delete folder “\(item.group.name)”?") },
                    onSelectGroup: { toggleSelection(of: item.members.map(\.id)) },
                    onDropDomains: { dropIntoGroup($0, group: item.group) }
                )
                .zebraRow(zebra["g:\(item.group.id)"] ?? 0)

                if !query.isEmpty || expandedGroups.contains(item.group.id) {
                    ForEach(item.members) { entry in
                        EntryRow(
                            entry: entry,
                            note: viewModel.notes.note(.deny, for: entry.id),
                            onNoteChange: { viewModel.notes.setNote($0, .deny, for: entry.id) },
                            isSelecting: isSelecting,
                            isSelected: selection.contains(entry.id),
                            onToggle: { value in Task { await viewModel.setActive(value, for: entry) } },
                            onSelect: { toggleSelection(of: [entry.id]) },
                            onDelete: { requestRowDelete([entry.id], title: "Delete this domain?") }
                        )
                        .padding(.leading, isSelecting ? 28 : 40)
                        .zebraRow(zebra["e:\(entry.id)"] ?? 0)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        // Dropping on a domain inside a folder files it in that folder.
                        .dropDestination(for: String.self) { dropped, _ in
                            dropIntoGroup(dropped, group: item.group)
                        }
                    }
                }
            }
            ForEach(visibleEntries) { entry in
                EntryRow(
                    entry: entry,
                    note: viewModel.notes.note(.deny, for: entry.id),
                    onNoteChange: { viewModel.notes.setNote($0, .deny, for: entry.id) },
                    isSelecting: isSelecting,
                    isSelected: selection.contains(entry.id),
                    onToggle: { value in Task { await viewModel.setActive(value, for: entry) } },
                    onSelect: { toggleSelection(of: [entry.id]) },
                    onDelete: { requestRowDelete([entry.id], title: "Delete this domain?") }
                )
                .zebraRow(zebra["e:\(entry.id)"] ?? 0)
                // Dropping on an ungrouped domain takes the dragged domain out of its folder.
                .dropDestination(for: String.self) { dropped, _ in
                    dropOutOfGroups(dropped)
                }
            }

            // Empty drop strip at the bottom, so there is always somewhere to drop to leave a folder.
            if !visibleGroups.isEmpty {
                Color.clear
                    .frame(height: 44)
                    .contentShape(Rectangle())
                    .listRowSeparator(.hidden)
                    .dropDestination(for: String.self) { dropped, _ in
                        dropOutOfGroups(dropped)
                    }
            }
        }
        .listStyle(.inset)
        .listRowSeparator(.hidden)
        .scrollContentBackground(.hidden)
        // Dropping a domain anywhere else in the list takes it out of its folder.
        .dropDestination(for: String.self) { dropped, _ in
            dropOutOfGroups(dropped)
        }
        // Animate reorders, but not the rows appearing/disappearing while the user types a search.
        .animation(query.isEmpty ? Self.uiAnimation : nil, value: orderKey)
        .overlay {
            if viewModel.isLoading && viewModel.entries.isEmpty {
                ProgressView()
            } else if visibleGroups.isEmpty && visibleEntries.isEmpty && viewModel.errorMessage == nil {
                if viewModel.isOffline && viewModel.entries.isEmpty {
                    OfflineEmptyState()
                } else if query.isEmpty {
                    ContentUnavailableView("No Blocked Domains", systemImage: "shield",
                                           description: Text("Click Add to block a domain."))
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
    }

    // MARK: Drag and drop

    /// Only real denylist domains can be moved (ignores any other dropped text).
    private func droppedDomains(_ dropped: [String]) -> Set<String> {
        Set(dropped).intersection(viewModel.entries.map(\.id))
    }

    private func dropIntoGroup(_ dropped: [String], group: DenylistGroup) -> Bool {
        let domains = droppedDomains(dropped)
        guard !domains.isEmpty else { return false }
        withAnimation(Self.uiAnimation) { viewModel.moveToGroup(domains, group: group) }
        return true
    }

    private func dropOutOfGroups(_ dropped: [String]) -> Bool {
        let grouped = Set(viewModel.groups.groups.flatMap(\.domains))
        let domains = droppedDomains(dropped).intersection(grouped)
        guard !domains.isEmpty else { return false }
        withAnimation(Self.uiAnimation) { viewModel.removeFromGroups(domains) }
        return true
    }

    // MARK: Trash list

    /// Large header so it's unmistakable you're inside the Trash, with a big Back button.
    private var trashHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                setMode(.browse)
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.body.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .keyboardShortcut(.cancelAction)

            HStack(spacing: 10) {
                Image(systemName: "trash.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Trash")
                        .font(.title2.weight(.bold))
                    Text("\(viewModel.recentlyDeleted.items.count) deleted \(viewModel.recentlyDeleted.items.count == 1 ? "domain" : "domains")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text("Deleted domains are kept for \(retentionLabel) and then removed automatically. Click the arrow to restore a domain, click the trash to delete it now, or click Edit to work on several at once.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    /// The Trash: deleted domains as a normal list under the header.
    private var trashList: some View {
        VStack(spacing: 8) {
            trashHeader

            List(Array(visibleDeletedItems.enumerated()), id: \.element.id) { index, item in
                TrashRow(
                    item: item,
                    note: viewModel.notes.note(.deny, for: item.id),
                    isSelecting: isSelecting,
                    isSelected: selection.contains(item.id),
                    onSelect: { toggleSelection(of: [item.id]) },
                    onRestore: { Task { await viewModel.restore([item.id]) } },
                    onDeleteNow: {
                        // Permanent deletion always asks: it can't be undone.
                        purgeTargets = [item.id]
                        showPurgeDialog = true
                    },
                    retentionDays: viewModel.recentlyDeleted.retentionDays
                )
                .zebraRow(index)
            }
            .listStyle(.inset)
            .listRowSeparator(.hidden)
            .scrollContentBackground(.hidden)
            // Rows leave and arrive smoothly when items are restored or deleted.
            .animation(Self.uiAnimation, value: visibleDeletedItems.map(\.id))
            .overlay {
                if visibleDeletedItems.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
    }

    /// Deletes the ticked domains, asking first unless the user turned confirmation off in Settings.
    private func requestDeleteSelection() {
        if preferences.confirmBeforeDeleting {
            showDeleteSelectionDialog = true
        } else {
            deleteSelection()
        }
    }

    /// Delete from a row's right-click menu: asks first unless confirmation is off in Settings.
    private func requestRowDelete(_ ids: [String], title: String) {
        rowDeleteTargets = Set(ids)
        rowDeleteTitle = title
        if preferences.confirmBeforeDeleting {
            showRowDeleteDialog = true
        } else {
            deleteRowTargets()
        }
    }

    private func deleteRowTargets() {
        let ids = rowDeleteTargets
        rowDeleteTargets = []
        selection.subtract(ids)
        Task { await viewModel.deleteDomains(ids) }
    }

    private func deleteSelection() {
        let ids = selectedDomains
        selection = []
        Task { await viewModel.deleteDomains(ids) }
    }

    private func toggleExpanded(_ group: DenylistGroup) {
        withAnimation(.easeInOut(duration: 0.28)) {
            if expandedGroups.contains(group.id) {
                expandedGroups.remove(group.id)
            } else {
                expandedGroups.insert(group.id)
            }
        }
    }

    /// Ticks the given domains, or unticks them if they are all already ticked.
    private func toggleSelection(of ids: [String]) {
        if ids.allSatisfy(selection.contains) {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
    }

    // MARK: Bottom bar: browse

    @ViewBuilder
    private var browseBar: some View {
        if mode == .trash {
            trashBrowseBar
        } else {
            listBar
        }
    }

    /// Inside the Trash only Edit is offered; the big Back button in the header is the way out.
    private var trashBrowseBar: some View {
        HStack {
            Button {
                setMode(.trashSelect)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .disabled(viewModel.recentlyDeleted.items.isEmpty)
            Spacer()
        }
    }

    /// Trash, Edit, Add; then the mode switch and the activity log.
    private var listBar: some View {
        HStack(spacing: 8) {
            trashButton

            Button {
                setMode(.select)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .disabled(viewModel.entries.isEmpty)

            Button {
                setMode(.add)
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)

            Spacer()

            // The mode switch and the activity log, joined in one pill the height of the bordered buttons.
            HStack(spacing: 0) {
                // Switches between the windowed app and the menu bar app.
                Button {
                    preferences.appMode = preferences.appMode == .window ? .menuBar : .window
                } label: {
                    Image(systemName: preferences.appMode == .window ? "menubar.arrow.up.rectangle" : "rectangle.expand.vertical")
                        .frame(width: 30, height: 24)
                        .contentShape(Rectangle())
                }
                .help(preferences.appMode == .window ? "Switch to Menu Bar App" : "Switch to Windowed App")
                .accessibilityLabel(preferences.appMode == .window ? "Switch to menu bar app" : "Switch to windowed app")

                Divider().frame(height: 14)

                Button {
                    setMode(mode == .logs ? .browse : .logs)
                } label: {
                    Image(systemName: "terminal.fill")
                        .foregroundStyle(mode == .logs ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                        .frame(width: 30, height: 24)
                        .contentShape(Rectangle())
                }
                .help(mode == .logs ? "Hide Activity Log" : "Show Activity Log")
                .accessibilityLabel("Activity Log")
            }
            .buttonStyle(.plain)
            .background(.quaternary.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(.quaternary))
        }
    }

    // MARK: Trash button

    /// Always shown: dimmed while the Trash is empty, "Trash (N)" when it has items. Drag a domain onto it to
    /// delete it (this asks first unless confirmation is off in Settings, like the right-click Delete).
    private var trashButton: some View {
        let count = viewModel.recentlyDeleted.items.count
        return Button {
            if count > 0 { setMode(.trash) }
        } label: {
            Label(count == 0 ? "Trash" : "Trash (\(count))", systemImage: "trash")
        }
        // Not `.disabled`, which would also refuse drops: an empty Trash still accepts the first domain.
        .opacity(count == 0 && !isTrashTargeted ? 0.45 : 1)
        .accessibilityHint(count == 0 ? "The Trash is empty" : "Shows deleted domains")
        .background(isTrashTargeted ? Color.red.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .dropDestination(for: String.self) { dropped, _ in
            let live = Set(viewModel.entries.map(\.id))
            let ids = dropped.filter(live.contains)
            guard !ids.isEmpty else { return false }
            requestRowDelete(ids, title: ids.count == 1 ? "Delete this domain?" : "Delete these \(ids.count) domains?")
            return true
        } isTargeted: { isTrashTargeted = $0 }
    }

    // MARK: Bottom bar: Trash edit

    private var trashSelectionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selectedDeletedIDs.isEmpty ? "Select domains" : "\(selectedDeletedIDs.count) selected")
                    .font(.subheadline.weight(.medium))
                Spacer()
                let visibleIDs = Set(visibleDeletedItems.map(\.id))
                let allSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: selection)
                Button(allSelected ? "Deselect All" : "Select All") {
                    if allSelected { selection.subtract(visibleIDs) } else { selection.formUnion(visibleIDs) }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Done") { setMode(.trash) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            if selectedDeletedIDs.isEmpty {
                Text("Select domains to restore them or delete them now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Button {
                        let ids = selectedDeletedIDs
                        selection = []
                        Task { await viewModel.restore(ids) }
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }

                    // Permanent deletion always asks: it can't be undone.
                    Button(role: .destructive) {
                        purgeTargets = selectedDeletedIDs
                        showPurgeDialog = true
                    } label: {
                        Label("Delete Now", systemImage: "xmark.bin")
                    }
                    .foregroundStyle(.red)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Bottom bar: select

    private var selectionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selectedDomains.isEmpty ? "Select domains" : "\(selectedDomains.count) selected")
                    .font(.subheadline.weight(.medium))
                Spacer()
                let allSelected = !visibleDomainIDs.isEmpty && visibleDomainIDs.isSubset(of: selection)
                Button(allSelected ? "Deselect All" : "Select All") {
                    if allSelected { selection.subtract(visibleDomainIDs) } else { selection.formUnion(visibleDomainIDs) }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Done") { setMode(.browse) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            if showNamePrompt {
                GroupNamePrompt(name: $newGroupName, isBusy: false, onCreate: createGroupFromSelection) {
                    showNamePrompt = false
                    newGroupName = ""
                }
            } else if !selectedDomains.isEmpty {
                // Buttons appear only when they apply to the current selection.
                HStack(spacing: 6) {
                    Button(role: .destructive) {
                        requestDeleteSelection()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .foregroundStyle(.red)

                    if anySelectedDisabled {
                        Button {
                            let ids = selectedDomains
                            Task { await viewModel.setActive(true, forDomains: ids) }
                        } label: {
                            Label("Enable", systemImage: "checkmark.circle")
                        }
                    }
                    if anySelectedActive {
                        Button {
                            let ids = selectedDomains
                            Task { await viewModel.setActive(false, forDomains: ids) }
                        } label: {
                            Label("Disable", systemImage: "minus.circle")
                        }
                    }

                    GroupMenu(
                        groups: viewModel.groups.groups,
                        showRemove: anySelectedGrouped,
                        // Data change and mode change share one animation, so nothing jumps twice.
                        onPick: { group in
                            withAnimation(Self.uiAnimation) {
                                viewModel.moveToGroup(selectedDomains, group: group)
                                setMode(.browse)
                            }
                        },
                        onRemove: {
                            withAnimation(Self.uiAnimation) {
                                viewModel.removeFromGroups(selectedDomains)
                                setMode(.browse)
                            }
                        },
                        onNewGroup: { withAnimation(Self.uiAnimation) { showNamePrompt = true } }
                    )
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    private func createGroupFromSelection() {
        let name = newGroupName
        let existing = selectedDomains.sorted()
        Task {
            if await viewModel.createGroup(name: name, existingDomains: existing) {
                setMode(.browse)
            }
        }
    }

    // MARK: Bottom bar: add

    private var addBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showNamePrompt {
                GroupNamePrompt(name: $newGroupName, isBusy: isAdding, onCreate: createGroupFromPaste) {
                    showNamePrompt = false
                    newGroupName = ""
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        addDomains()
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isAdding || !hasNewDomainsText)

                    GroupMenu(
                        groups: viewModel.groups.groups,
                        onPick: { group in addDomains(to: group) },
                        onNewGroup: { withAnimation(Self.uiAnimation) { showNamePrompt = true } }
                    )
                    .disabled(isAdding || !hasNewDomainsText)

                    if isAdding { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Cancel") { setMode(.browse) }
                }
            }
        }
    }

    private func addDomains(to group: DenylistGroup? = nil) {
        let text = newDomains
        isAdding = true
        Task {
            let handled = await viewModel.addDomains(text, to: group)
            isAdding = false
            if handled {
                newDomains = ""
                setMode(.browse)
            }
        }
    }

    private func createGroupFromPaste() {
        let name = newGroupName
        let text = newDomains
        isAdding = true
        Task {
            let created = await viewModel.createGroup(name: name, pastedText: text)
            isAdding = false
            if created {
                newDomains = ""
                setMode(.browse)
            }
        }
    }
}

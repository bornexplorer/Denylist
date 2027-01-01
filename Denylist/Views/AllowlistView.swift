import SwiftUI

/// "Allow List" tab: search, switches, delete buttons and an add box for one or many domains.
struct AllowlistView: View {
    let viewModel: AllowlistViewModel

    @State private var searchText = ""
    @State private var newDomains = ""
    @FocusState private var searchFocused: Bool
    /// The domain whose note editor is open.
    @State private var noteTarget: String?

    private var query: String {
        searchText.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private var visibleEntries: [DenylistEntry] {
        let all = viewModel.entries
        return query.isEmpty ? all : all.filter {
            $0.id.contains(query) || viewModel.notes.matches(query, .allow, for: $0.id)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            searchField
            TabDescription()

            // Offline: a slim banner above the (saved) list instead of an error.
            if viewModel.isOffline {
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

            List(Array(visibleEntries.enumerated()), id: \.element.id) { pair in
                row(pair.element).zebraRow(pair.offset)
            }
            .listStyle(.inset)
            .listRowSeparator(.hidden)
            .scrollContentBackground(.hidden)
            // Animate adds and removals, but not rows filtering while the user types a search.
            .animation(query.isEmpty ? .easeInOut(duration: 0.2) : nil, value: viewModel.entries.map(\.id))
            .overlay {
                if viewModel.isLoading && viewModel.entries.isEmpty {
                    ProgressView()
                } else if visibleEntries.isEmpty && viewModel.errorMessage == nil {
                    if viewModel.isOffline && viewModel.entries.isEmpty {
                        OfflineEmptyState()
                    } else if query.isEmpty {
                        ContentUnavailableView("No Allowed Domains", systemImage: "checkmark.shield",
                                               description: Text("Domains you add here are never blocked."))
                    } else {
                        ContentUnavailableView.search(text: searchText)
                    }
                }
            }

            addBox
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.isOffline)
        .task { await viewModel.refresh() }
        // Esc with a search typed clears it and shows the full list again.
        .onKeyPress(.escape) {
            guard !searchText.isEmpty else { return .ignored }
            searchText = ""
            return .handled
        }
        // ⌘F: jump to the search field.
        .hiddenShortcut("Search", key: "f") { searchFocused = true }
    }

    // MARK: Pieces

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(viewModel.entries.isEmpty ? "Search Allow List"
                                                : "Search Allow List • \(countText(viewModel.entries.count, "domain"))",
                      text: $searchText)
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

    private func row(_ entry: DenylistEntry) -> some View {
        HStack(spacing: 8) {
            Text(entry.id)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(entry.id)
                .foregroundStyle(entry.active ? .primary : .secondary)
            Spacer()
            Button {
                Task { await viewModel.delete(entry) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove from Allow List")
            .accessibilityLabel("Remove \(entry.id)")
            if let note = viewModel.notes.note(.allow, for: entry.id) {
                NoteIcon(title: entry.id, note: note) { noteTarget = entry.id }
            }
            Toggle(entry.id, isOn: Binding(
                get: { entry.active },
                set: { value in Task { await viewModel.setActive(value, for: entry) } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(entry.active ? "Allowed. Click to disable." : "Disabled. Click to enable.")
        }
        .padding(.vertical, 2)
        .noteEditor(isPresented: Binding(get: { noteTarget == entry.id },
                                         set: { if !$0 && noteTarget == entry.id { noteTarget = nil } }),
                    title: entry.id, note: viewModel.notes.note(.allow, for: entry.id),
                    onSave: { viewModel.notes.setNote($0, .allow, for: entry.id) })
        .contextMenu {
            Button { Clipboard.copy(entry.id) } label: {
                Label("Copy Domain", systemImage: "doc.on.doc").labelStyle(.titleAndIcon)
            }
            NoteMenuItems(note: viewModel.notes.note(.allow, for: entry.id),
                          edit: { noteTarget = entry.id },
                          remove: { viewModel.notes.setNote("", .allow, for: entry.id) })
            Divider()
            Button(role: .destructive) { Task { await viewModel.delete(entry) } } label: {
                Label("Delete", systemImage: "trash").labelStyle(.titleAndIcon)
            }
        }
    }

    private var addBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Domains to allow", text: $newDomains,
                      prompt: Text("One or more domains, separated by new lines, commas, or spaces"),
                      axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                if viewModel.isAdding { ProgressView().controlSize(.small) }
                Button {
                    add()
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isAdding || newDomains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func add() {
        let text = newDomains
        Task {
            if await viewModel.addDomains(text) { newDomains = "" }
        }
    }
}

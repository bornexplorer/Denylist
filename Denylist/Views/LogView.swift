import SwiftUI

/// Session activity log: requests and actions since the popover was opened. In memory only.
struct LogView: View {
    let logs: LogStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: onBack) {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text("Activity Log")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button("Clear") { logs.clear() }
                    .buttonStyle(.borderless)
                    .disabled(logs.entries.isEmpty)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(logs.entries) { entry in
                            LogRow(entry: entry).id(entry.id)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if logs.entries.isEmpty {
                        Text("No activity yet")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: logs.entries.count) {
                    if let last = logs.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .onAppear {
                    if let last = logs.entries.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }

            Text("Kept in memory only and cleared when this window closes.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(entry.date, format: .dateTime.hour().minute().second())
                .foregroundStyle(.secondary)
            Text(entry.message)
                .foregroundStyle(color)
                .textSelection(.enabled)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private var color: Color {
        switch entry.level {
        case .info: .primary
        case .warning: .orange
        case .error: .red
        }
    }
}

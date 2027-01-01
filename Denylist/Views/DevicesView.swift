import SwiftUI

/// "Devices" tab: the devices that used the current profile in the chosen period, with their query counts.
/// The row for the device Denylist is running on gets a "This Device" pill when it can be recognised.
///
/// The table is a plain card that is exactly as tall as its rows (no empty striped rows below them).
struct DevicesView: View {
    @Bindable var viewModel: DevicesViewModel

    /// Width reserved for the numbers, shared by the column title and the rows so they line up.
    private static let queriesColumnWidth: CGFloat = 70

    var body: some View {
        VStack(spacing: 10) {
            rangePicker

            // Offline: a slim banner above the numbers that are already on screen.
            if viewModel.isOffline {
                OfflineBanner(savedAt: viewModel.devices.isEmpty ? nil : viewModel.lastLoadedAt,
                              isRetrying: viewModel.isLoading) {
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
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.isOffline)
        .task { await viewModel.refresh() }
    }

    /// The time frame, the same choices as the NextDNS website.
    private var rangePicker: some View {
        HStack {
            Text("Time frame")
                .foregroundStyle(.secondary)
            Spacer()
            Picker("Time frame", selection: $viewModel.range) {
                ForEach(DeviceRange.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        .font(.callout)
    }

    @ViewBuilder
    private var content: some View {
        if !viewModel.devices.isEmpty {
            ScrollView {
                table
            }
            .scrollBounceBehavior(.basedOnSize)
            .animation(.easeInOut(duration: 0.2), value: viewModel.devices)
        } else if viewModel.isLoading {
            ProgressView()
                .frame(maxHeight: .infinity)
        } else if viewModel.isOffline {
            OfflineEmptyState()
        } else if viewModel.errorMessage == nil {
            ContentUnavailableView("No Devices", systemImage: "desktopcomputer",
                                   description: Text("No device used this profile in the last \(viewModel.range.phrase)."))
        }
    }

    /// A summary line, a divider, then one row per device.
    private var table: some View {
        VStack(spacing: 0) {
            summary
            Divider()
            ForEach(viewModel.devices) { device in
                row(device, isThisDevice: device.id == viewModel.thisDeviceID)
                if device.id != viewModel.devices.last?.id {
                    Divider().padding(.leading, 44)
                }
            }
        }
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Which period this is, and what the right column counts, with the number of devices.
    private var summary: some View {
        let count = viewModel.devices.count
        return HStack(spacing: 10) {
            Text(count == 1 ? "1 device" : "\(count) devices")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Queries")
                .frame(width: Self.queriesColumnWidth, alignment: .trailing)
                .help("DNS queries in the last \(viewModel.range.phrase)")
            Text("Blocked")
                .foregroundStyle(.red)
                .frame(width: Self.queriesColumnWidth, alignment: .trailing)
                .help("Queries NextDNS blocked in the last \(viewModel.range.phrase)")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Only the "This Device" pill is tinted; the rest of the row looks like any other.
    private func row(_ device: DeviceActivity, isThisDevice: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: device.systemImage)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(device.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isThisDevice {
                        Text("This Device")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                if let detail = device.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            metric(device.queries.formatted(), help: "\(device.queries.formatted()) queries", color: .secondary)
            metric(device.blocked?.formatted() ?? "–",
                   help: device.blocked.map { "\($0.formatted()) blocked" } ?? "Blocked count unavailable",
                   color: device.blocked == nil ? .secondary : .red)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// One number in the Queries or Blocked column. While a new time frame loads, a small spinner stands in
    /// for it, so the rest of the screen stays as it is.
    private func metric(_ text: String, help: String, color: Color) -> some View {
        Group {
            if viewModel.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Text(text)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .help(help)
            }
        }
        .frame(width: Self.queriesColumnWidth, alignment: .trailing)
    }
}

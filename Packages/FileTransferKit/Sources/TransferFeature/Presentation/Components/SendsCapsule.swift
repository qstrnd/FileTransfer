import CoreUI
import Domain
import SwiftUI

/// One send as `SendsCapsule` shows it. Both OutgoingBatchTransfer and
/// OutgoingContactTransfer map to this type, avoiding protocol-based generic
/// constraints that conflict with the module-wide @MainActor default isolation.
nonisolated struct SendingTransferStatus: Identifiable, Equatable {
    let id: UUID
    /// What is sent, e.g. a file's name. Nil for a send of an earlier launch.
    var title: String?
    /// The device, when there's only one.
    var recipient: String?
    let totalItems: Int
    let peerCount: Int
    let isComplete: Bool
    /// Byte-level progress 0–1. For contact transfers this is binary (0 or 1).
    let progress: Double
    /// Bytes of all items for all devices; 0 while unknown.
    var totalBytes: Double = 0
    /// Item-sends that terminally failed (all transports/retries exhausted).
    var failedItems: Int = 0
    /// A failed send can be sent again to a device it failed for.
    var canRetry = false
    /// Waiting for the device to come back.
    var isPaused = false
    /// The device had no room.
    var lacksSpace = false

    var hasFailed: Bool { isComplete && failedItems > 0 }
}

/// All sends in one line.
nonisolated enum SendsSummary: Equatable {
    case sending(items: Int, progress: Double)
    case paused(progress: Double)
    case failed(items: Int)
    case sent

    /// Nil when there are none. A failure comes first, since it needs the user;
    /// what is sent already doesn't count while something else is on its way.
    init?(_ sends: [SendingTransferStatus]) {
        guard !sends.isEmpty else { return nil }
        let failed = sends.filter(\.hasFailed)
        let open = sends.filter { !$0.isComplete }
        // By size, so a small file doesn't make a film look half sent.
        let total = open.reduce(0) { $0 + $1.totalBytes }
        let progress = total > 0
            ? open.reduce(0) { $0 + $1.progress * $1.totalBytes } / total
            : open.reduce(0) { $0 + $1.progress } / Double(max(1, open.count))
        if !failed.isEmpty {
            self = .failed(items: failed.reduce(0) { $0 + $1.failedItems })
        } else if open.contains(where: { !$0.isPaused }) {
            self = .sending(items: open.reduce(0) { $0 + $1.totalItems }, progress: progress)
        } else if !open.isEmpty {
            self = .paused(progress: progress)
        } else {
            self = .sent
        }
    }
}

/// Follows the sends under way without getting in the way: a capsule that opens
/// into a list where each can be cancelled, or retried when it failed.
struct SendsCapsule: View {
    let sends: [SendingTransferStatus]
    @Binding var isExpanded: Bool
    /// The list opens above the capsule rather than below.
    var opensUpwards = false
    /// Closed, only the progress shows.
    var isCompact = false
    /// Of the closed capsule; it stays clear of what's beside it.
    var maxWidth: CGFloat = .infinity
    let onCancel: (UUID) -> Void
    var onRetry: (UUID) -> Void = { _ in }
    var onClose: (UUID) -> Void = { _ in }

    static let height: CGFloat = 44
    private static let listWidth: CGFloat = 380
    /// About four sends; more scroll.
    private static let listHeight: CGFloat = 300

    var body: some View {
        ZStack {
            if let summary = SendsSummary(sends) {
                VStack(spacing: 0) {
                    if isExpanded, opensUpwards { list; Divider() }
                    header(summary)
                    if isExpanded, !opensUpwards { Divider(); list }
                }
                .frame(maxWidth: isExpanded ? Self.listWidth : maxWidth)
                .fixedSize(horizontal: !isExpanded, vertical: true)
                // Open, it covers the devices, whose names would show between its lines.
                .glassEffect(
                    .regular.tint(Color(.systemBackground).opacity(isExpanded ? 0.8 : 0)),
                    in: RoundedRectangle(cornerRadius: Self.height / 2, style: .continuous))
                .shadow(color: .black.opacity(0.16), radius: 16, y: 4)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.spring(duration: 0.35), value: isExpanded)
        .animation(.spring(duration: 0.35), value: sends.map(\.id))
        .animation(.spring(duration: 0.35), value: sends.map(\.isComplete))
    }

    // MARK: - Capsule

    private func header(_ summary: SendsSummary) -> some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 10) {
                indicator(summary).frame(width: 22, height: 22)
                if isExpanded || !isCompact {
                    title(summary)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                if let progress = Self.progress(summary) {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if isExpanded { Spacer(minLength: 0) }
                Image(systemName: isExpanded != opensUpwards ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title(summary))
        .accessibilityValue(Self.progress(summary).map { Text($0.formatted(.percent.precision(.fractionLength(0)))) } ?? Text(verbatim: ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("sends")
    }

    private static func progress(_ summary: SendsSummary) -> Double? {
        switch summary {
        case .sending(_, let progress), .paused(let progress): progress
        case .failed, .sent: nil
        }
    }

    private func title(_ summary: SendsSummary) -> Text {
        switch summary {
        case .sending(let items, _): Text("Sending \(items) items")
        case .paused: Text("Paused")
        case .failed(let items): Text("Failed to send \(items) items")
        case .sent: Text("Sent!")
        }
    }

    @ViewBuilder
    private func indicator(_ summary: SendsSummary) -> some View {
        switch summary {
        case .sending(_, let progress): ring(progress, color: .accentColor)
        case .paused(let progress):
            ring(progress, color: .secondary)
                .overlay { Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
        case .failed: Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.red)
        case .sent: Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
        }
    }

    private func ring(_ progress: Double, color: Color) -> some View {
        ZStack {
            Circle().stroke(Color(.systemFill), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1.5)
    }

    // MARK: - List

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(sends) { send in
                    if send.id != sends.first?.id { Divider().padding(.leading, 16) }
                    row(send)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: Self.listHeight)
        .transition(.opacity)
    }

    private func row(_ send: SendingTransferStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if let title = send.title { Text(verbatim: title) } else { Text("Sending \(send.totalItems) items") }
                    }
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    Group {
                        if let recipient = send.recipient { Text(verbatim: recipient) } else { Text("to \(send.peerCount) devices") }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                actions(send)
            }
            if send.hasFailed {
                HStack(spacing: 12) {
                    Text(send.lacksSpace ? "There isn’t enough space on the other device." : "Failed to send \(send.failedItems) items")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if send.canRetry {
                        Button("Retry") { onRetry(send.id) }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                    }
                }
            } else if !send.isComplete {
                ProgressView(value: min(1, max(0, send.progress)))
                    .tint(send.isPaused ? .secondary : .accentColor)
                if send.isPaused {
                    Text("The rest is sent once the devices are connected again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Without background transfer, suspending the app cancels the
                // upload — tell the user to keep it open until it's done.
                if !TransferFeatureFlags.backgroundTransferAndLiveActivity { KeepAppOpenHint() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func actions(_ send: SendingTransferStatus) -> some View {
        if send.hasFailed {
            closeButton("Close") { onClose(send.id) }
        } else if send.isComplete {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
                .accessibilityLabel(Text("Sent!"))
        } else {
            closeButton("Cancel") { onCancel(send.id) }
        }
    }

    private func closeButton(_ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Color(.tertiarySystemFill), in: .circle)
                // As large as a finger needs, without making the row higher.
                .padding(8)
                .contentShape(.circle)
                .padding(-8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

extension OutgoingBatchSender {
    func status(connected: [Peer]) -> SendingTransferStatus? {
        guard let transfer else { return nil }
        return SendingTransferStatus(
            id: id, title: title, recipient: recipients.count == 1 ? recipients[0].displayName : nil,
            totalItems: transfer.totalItems, peerCount: transfer.peerCount,
            isComplete: transfer.isComplete, progress: transfer.progress, totalBytes: transfer.totalBytes,
            failedItems: transfer.failures, canRetry: connected.contains { retryablePeerIDs.contains($0.id) },
            isPaused: transfer.isPaused, lacksSpace: transfer.lacksSpace)
    }
}

extension OutgoingContactTransfer {
    var sendingStatus: SendingTransferStatus {
        SendingTransferStatus(id: id, totalItems: totalItems, peerCount: peerCount,
                              isComplete: isComplete, progress: isComplete ? 1 : 0)
    }
}

// MARK: - Previews

#if DEBUG
extension SendingTransferStatus {
    static let samples = [
        SendingTransferStatus(id: UUID(), title: "Holiday film.mov", recipient: "🦊 Fox", totalItems: 1, peerCount: 1, isComplete: false, progress: 0.42),
        SendingTransferStatus(id: UUID(), title: "5 photos", totalItems: 5, peerCount: 2, isComplete: false, progress: 0.2, isPaused: true),
        SendingTransferStatus(id: UUID(), title: "Report.pdf", recipient: "🦉 Owl", totalItems: 1, peerCount: 1, isComplete: true, progress: 0.6, failedItems: 1, canRetry: true),
        SendingTransferStatus(id: UUID(), title: "Notes.txt", recipient: "🦉 Owl", totalItems: 1, peerCount: 1, isComplete: true, progress: 1),
    ]
}

private struct SendsCapsulePreview: View {
    @State var sends = SendingTransferStatus.samples
    @State var isExpanded = false

    var body: some View {
        ZStack(alignment: .top) {
            Color(.systemGroupedBackground).ignoresSafeArea()
            SendsCapsule(sends: sends, isExpanded: $isExpanded, onCancel: { id in sends.removeAll { $0.id == id } },
                         onClose: { id in sends.removeAll { $0.id == id } })
        }
    }
}

#Preview("Sends — closed") { SendsCapsulePreview(sends: Array(SendingTransferStatus.samples.prefix(1))) }
#Preview("Sends — open") { SendsCapsulePreview(isExpanded: true) }
#endif

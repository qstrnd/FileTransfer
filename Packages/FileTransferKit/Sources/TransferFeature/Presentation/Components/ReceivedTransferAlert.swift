import CoreUI
import Domain
import SwiftUI

/// One button in a received-transfer alert's action list.
struct ReceivedAlertAction: Identifiable {
    let id = UUID()
    let title: String
    let action: () -> Void
}

/// Shared chrome for the "you received X" alerts (media / file / text / contact).
///
/// Owns the modal scrim, glass card, sender header, the row that says whether
/// the item stays in the history, and the action-button list, so the received-transfer alerts stay
/// visually and behaviourally unified. Each specific alert supplies only its
/// subtitle, preview content, and actions.
///
/// See `ReceivedHistoryViewModel` for what the choice in that row does.
struct ReceivedTransferAlert<Transfer: Identifiable, Content: View>: View where Transfer.ID == UUID {
    /// Nil hides the alert; the view stays in the hierarchy so transitions play.
    let transfer: Transfer?
    let senderName: (Transfer) -> String
    let subtitle: (Transfer) -> String
    let historyChoice: (UUID) -> Binding<ReceivedHistoryChoice>
    @ViewBuilder let content: (Transfer) -> Content
    /// Action buttons grouped into rows; each row lays its buttons out as
    /// equal-width capsules side by side (e.g. `[[Save to Gallery, Save to
    /// Files], [Share], [Close]]`).
    let actionRows: (Transfer) -> [[ReceivedAlertAction]]

    /// Compact height = phone landscape. The stacked card is taller than the
    /// screen there, so the card splits into two scrollable columns.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            if transfer != nil {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                    .allowsHitTesting(true)
                    .transition(.opacity)
            }
            if let transfer {
                card(for: transfer)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(.spring(duration: 0.3), value: transfer?.id)
    }

    // MARK: - Card

    @ViewBuilder
    private func card(for transfer: Transfer) -> some View {
        Group {
            if isCompactHeight {
                landscapeCard(for: transfer)
            } else {
                portraitCard(for: transfer)
            }
        }
        // Behind the content, not on it: a menu opens out of the glass its
        // button is in, and would take the whole card with it.
        .background {
            Color.clear.glassEffect(in: RoundedRectangle(cornerRadius: .dialogCardCornerRadius, style: .continuous))
        }
        .frame(maxWidth: isCompactHeight ? 720 : 400)
        .padding(.horizontal, 24)
        .padding(.vertical, isCompactHeight ? 8 : 24)
    }

    private func portraitCard(for transfer: Transfer) -> some View {
        VStack(spacing: 0) {
            header(for: transfer)
            Divider()
            // Scrolls only when the content doesn't fit, so long text or a
            // large preview can never push the action buttons off screen.
            scrollingIfNeeded { content(transfer) }
            Divider()
            historyRow(for: transfer)
            Divider()
            actionButtons(for: transfer)
        }
    }

    /// Phone landscape: sender + preview on the left, history + actions on the
    /// right, each column scrolling on its own when it doesn't fit.
    private func landscapeCard(for transfer: Transfer) -> some View {
        HStack(spacing: 0) {
            scrollingIfNeeded {
                VStack(spacing: 0) {
                    header(for: transfer)
                    Divider()
                    content(transfer)
                }
            }
            .frame(maxWidth: .infinity)
            // A preview scrolled to the edge would stick out of the card's corners.
            .clipShape(UnevenRoundedRectangle(
                topLeadingRadius: .dialogCardCornerRadius, bottomLeadingRadius: .dialogCardCornerRadius,
                style: .continuous
            ))

            Divider()

            scrollingIfNeeded {
                VStack(spacing: 0) {
                    historyRow(for: transfer)
                    Divider()
                    actionButtons(for: transfer)
                }
            }
            .frame(width: 300)
        }
    }

    private func header(for transfer: Transfer) -> some View {
        let (emoji, name) = Peer.parseDisplayName(senderName(transfer))
        return VStack(spacing: 6) {
            EmojiGlyph(emoji: emoji, size: isCompactHeight ? 32 : 44)
            Text(name)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(subtitle(transfer))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, isCompactHeight ? 14 : 24)
        .padding(.horizontal, 20)
        .padding(.bottom, isCompactHeight ? 10 : 16)
    }

    /// The content as is when it fits the offered height, otherwise wrapped
    /// in a vertical scroll view.
    private func scrollingIfNeeded<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        let body = content()
        return ViewThatFits(in: .vertical) {
            body
            ScrollView(.vertical) { body }
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: - History

    /// A pop-up button across the row, drawn like the ones in Settings: the
    /// current choice in gray with up and down chevrons.
    private func historyRow(for transfer: Transfer) -> some View {
        let choice = historyChoice(transfer.id)
        return Menu {
            // Two pickers: sections within one lose their divider.
            // With history off there is nothing to leave this one out of.
            if choice.wrappedValue != .all(.disabled) {
                Section { picker(choice, [.notThisOne]) }
            }
            Section {
                picker(choice, HistoryRetention.allCases.map(ReceivedHistoryChoice.all))
            }
        } label: {
            HStack(spacing: 6) {
                Text("Keep in History")
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(choice.wrappedValue.title)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Keep in History")
        .accessibilityValue(choice.wrappedValue.title)
    }

    private func picker(_ choice: Binding<ReceivedHistoryChoice>, _ options: [ReceivedHistoryChoice]) -> some View {
        Picker("Keep in History", selection: choice) {
            ForEach(options, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    // MARK: - Actions

    private func actionButtons(for transfer: Transfer) -> some View {
        let rows = actionRows(transfer)
        return VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 10) {
                    ForEach(Array(row.enumerated()), id: \.element.id) { column, action in
                        // The first action is the one most people want.
                        Button(action.title, action: action.action)
                            .buttonStyle(.card(rowIndex == 0 && column == 0 ? .primary : .secondary))
                    }
                }
            }
        }
        .padding(16)
    }
}

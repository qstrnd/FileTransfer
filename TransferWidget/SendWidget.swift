import AppIntents
import ShareHandoff
import SwiftUI
import WidgetKit

/// The choice in the small widget's settings.
enum WidgetAction: String, AppEnum {
    case clipboard, latestPhoto, browser

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Action"
    static let caseDisplayRepresentations: [WidgetAction: DisplayRepresentation] = [
        .clipboard: "Send Clipboard", .latestPhoto: "Send Latest Photo", .browser: "Share in a Browser",
    ]

    var launch: LaunchAction {
        switch self {
        case .clipboard: .clipboard
        case .latestPhoto: .latestPhoto
        case .browser: .browser
        }
    }
}

struct SendWidgetSettings: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Send"

    @Parameter(title: "Action", default: .clipboard)
    var action: WidgetAction

    @Parameter(title: "Send to")
    var device: WidgetDeviceEntity?

    /// The medium widget has all actions, and the browser needs no device.
    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemMedium) {
            Summary { \.$device }
        } otherwise: {
            When(\.$action, .equalTo, .browser) {
                Summary { \.$action }
            } otherwise: {
                Summary {
                    \.$action
                    \.$device
                }
            }
        }
    }
}

/// Starts sending with one tap: one action in the small sizes, all in the medium one.
struct SendWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetDeviceStore.widgetKind, intent: SendWidgetSettings.self, provider: SendWidgetProvider()) {
            SendWidgetView(entry: $0)
        }
        .configurationDisplayName("Send")
        .description("Start sending the clipboard or your latest photo, or show the QR code for a browser.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

struct SendWidgetEntry: TimelineEntry {
    let date: Date
    let action: WidgetAction
    var device: WidgetDeviceEntity?
    var linkKey: String?

    init(date: Date = .now, action: WidgetAction, device: WidgetDeviceEntity? = nil, linkKey: String? = nil) {
        self.date = date
        self.action = action
        self.device = device?.deviceID == nil ? nil : device
        self.linkKey = linkKey
    }

    func url(for action: WidgetAction) -> URL {
        LaunchRequest(action: action.launch, deviceID: device?.deviceID).url(key: linkKey)
    }

    /// Whom `action` sends to; nil when that's chosen in the app.
    func recipient(of action: WidgetAction) -> String? { action == .browser ? nil : device?.name }
}

/// Nothing in it changes by itself; the app reloads it when its devices change.
struct SendWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SendWidgetEntry { SendWidgetEntry(action: .clipboard) }

    func snapshot(for settings: SendWidgetSettings, in context: Context) async -> SendWidgetEntry {
        entry(for: settings)
    }

    func timeline(for settings: SendWidgetSettings, in context: Context) async -> Timeline<SendWidgetEntry> {
        Timeline(entries: [entry(for: settings)], policy: .never)
    }

    private func entry(for settings: SendWidgetSettings) -> SendWidgetEntry {
        SendWidgetEntry(action: settings.action, device: settings.device, linkKey: WidgetDeviceStore()?.linkKey)
    }
}

struct SendWidgetView: View {
    let entry: SendWidgetEntry
    private var action: WidgetAction { entry.action }
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .containerBackground(for: .widget) { Color(.systemBackground) }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: action.symbol).font(.title2)
            }
            .widgetURL(entry.url(for: action))
            .accessibilityLabel(Text(action.title))
            .accessibilityValue(Text(verbatim: entry.recipient(of: action) ?? ""))
        case .systemMedium:
            HStack(alignment: .top, spacing: 0) {
                ForEach([WidgetAction.clipboard, .latestPhoto, .browser], id: \.rawValue) { action in
                    Link(destination: entry.url(for: action)) {
                        VStack(spacing: entry.device == nil ? 10 : 6) {
                            symbol(action, size: entry.device == nil ? 60 : 50)
                            Text(action.title)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: entry.device == nil)
                                .minimumScaleFactor(0.8)
                            recipient(of: action)
                        }
                        .padding(.horizontal, 2)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        default:
            VStack(alignment: .leading) {
                symbol(action, size: 52)
                Spacer(minLength: 8)
                Text(action.title)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                recipient(of: action)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(entry.url(for: action))
        }
    }

    @ViewBuilder
    private func recipient(of action: WidgetAction) -> some View {
        if let name = entry.recipient(of: action) {
            Text(verbatim: name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func symbol(_ action: WidgetAction, size: CGFloat) -> some View {
        Image(systemName: action.symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(action.tint)
            .frame(width: size, height: size)
            .background(action.tint.opacity(0.15), in: Circle())
            .widgetAccentable()
    }
}

private extension WidgetAction {
    var title: LocalizedStringResource {
        switch self {
        case .clipboard: "Send Clipboard"
        case .latestPhoto: "Send Latest Photo"
        case .browser: "Share in a Browser"
        }
    }

    var symbol: String {
        switch self {
        case .clipboard: "doc.on.clipboard"
        case .latestPhoto: "photo"
        case .browser: "qrcode"
        }
    }

    /// The colors of the share buttons in the app.
    var tint: Color {
        switch self {
        case .clipboard: Color(.systemIndigo)
        case .latestPhoto: Color(.systemPink)
        case .browser: Color(.systemBlue)
        }
    }
}

#Preview(as: .systemMedium) { SendWidget() } timeline: { SendWidgetEntry(action: .clipboard) }
#Preview(as: .systemSmall) { SendWidget() } timeline: { SendWidgetEntry(action: .latestPhoto) }

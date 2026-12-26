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
}

/// Starts sending with one tap: one action in the small sizes, all in the medium one.
struct SendWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "com.qstrnd.FileTransfer.send", intent: SendWidgetSettings.self, provider: SendWidgetProvider()) {
            SendWidgetView(action: $0.action)
        }
        .configurationDisplayName("Send")
        .description("Start sending the clipboard or your latest photo, or show the QR code for a browser.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

struct SendWidgetEntry: TimelineEntry {
    let date: Date
    let action: WidgetAction
}

/// Nothing in it changes by itself.
struct SendWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SendWidgetEntry { SendWidgetEntry(date: .now, action: .clipboard) }

    func snapshot(for settings: SendWidgetSettings, in context: Context) async -> SendWidgetEntry {
        SendWidgetEntry(date: .now, action: settings.action)
    }

    func timeline(for settings: SendWidgetSettings, in context: Context) async -> Timeline<SendWidgetEntry> {
        Timeline(entries: [SendWidgetEntry(date: .now, action: settings.action)], policy: .never)
    }
}

struct SendWidgetView: View {
    let action: WidgetAction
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
            .widgetURL(action.launch.url)
            .accessibilityLabel(Text(action.title))
        case .systemMedium:
            HStack(spacing: 0) {
                ForEach([WidgetAction.clipboard, .latestPhoto, .browser], id: \.rawValue) { action in
                    Link(destination: action.launch.url) {
                        VStack(spacing: 10) {
                            symbol(action, size: 60)
                            Text(action.title)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                                .minimumScaleFactor(0.8)
                        }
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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(action.launch.url)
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

#Preview(as: .systemMedium) { SendWidget() } timeline: { SendWidgetEntry(date: .now, action: .clipboard) }
#Preview(as: .systemSmall) { SendWidget() } timeline: { SendWidgetEntry(date: .now, action: .latestPhoto) }

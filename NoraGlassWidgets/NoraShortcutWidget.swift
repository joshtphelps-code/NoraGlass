import AppIntents
import SwiftUI
import WidgetKit

// The system owns the selected action. No shortcut name, credentials, or app state
// is read from the containing app, and there is deliberately no default action.
struct NoraShortcutConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Nora shortcut" }
    static var description: IntentDescription {
        IntentDescription("Choose the existing Nora shortcut that starts ChatGPT Voice.")
    }

    @Parameter(title: "Shortcut")
    var shortcut: SystemShortcut?
}

struct NoraShortcutEntry: TimelineEntry {
    let date: Date
    let configuration: NoraShortcutConfiguration
}

struct NoraShortcutProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NoraShortcutEntry {
        NoraShortcutEntry(date: Date(), configuration: NoraShortcutConfiguration())
    }

    func snapshot(for configuration: NoraShortcutConfiguration, in context: Context) async -> NoraShortcutEntry {
        NoraShortcutEntry(date: Date(), configuration: configuration)
    }

    func timeline(for configuration: NoraShortcutConfiguration, in context: Context) async -> Timeline<NoraShortcutEntry> {
        Timeline(entries: [NoraShortcutEntry(date: Date(), configuration: configuration)], policy: .never)
    }
}

struct NoraShortcutWidget: Widget {
    let kind = "NoraGlass.Shortcut"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: NoraShortcutConfiguration.self,
            provider: NoraShortcutProvider()
        ) { entry in
            NoraShortcutWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Nora shortcut")
        .description("Edit this widget to choose your existing Nora shortcut. iOS may ask you to unlock.")
        // Inline accessories cannot contain interactive buttons.
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct NoraShortcutWidgetView: View {
    let entry: NoraShortcutEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let shortcut = entry.configuration.shortcut {
            // This system intent is supported only in a widget Button. It does not
            // run through UIApplication.open or wake the containing app's audio.
            Button(intent: RunSystemShortcutIntent(shortcut: shortcut)) {
                shortcutLabel(shortcut)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Run shortcut"))
            .accessibilityValue(Text(shortcut.displayRepresentation.title))
            .accessibilityHint("Runs your selected shortcut. iOS may ask you to unlock.")
        } else {
            configurationLabel
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Edit this widget and choose the existing Nora shortcut.")
        }
    }

    @ViewBuilder
    private func shortcutLabel(_ shortcut: SystemShortcut) -> some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "waveform")
                    .font(.title2)
                    .widgetAccentable()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.title2)
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 2) {
                    Text("NoraGlass")
                        .font(.caption2)
                    Text(shortcut.displayRepresentation.title)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private var configurationLabel: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "gearshape")
                    Text("Set up")
                        .font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("Edit widget", systemImage: "gearshape")
                    .font(.headline)
                Text("Choose Nora shortcut")
                    .font(.caption)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

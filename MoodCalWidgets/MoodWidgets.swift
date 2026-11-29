import Foundation
import SwiftUI
import WidgetKit

private struct WidgetMoment: TimelineEntry { let date: Date }

private struct LauncherTimeline: TimelineProvider {
    func placeholder(in context: Context) -> WidgetMoment { WidgetMoment(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (WidgetMoment) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetMoment>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

private struct HomeLauncher: View {
    let expanded: Bool
    @Environment(\.widgetFamily) private var family
    private let colors: [Color] = [
        Color(red: 0.87, green: 0.93, blue: 0.87), Color(red: 0.75, green: 0.84, blue: 0.77),
        Color(red: 0.59, green: 0.73, blue: 0.63), Color(red: 0.28, green: 0.47, blue: 0.38),
        Color(red: 0.13, green: 0.34, blue: 0.26),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: "calendar").font(expanded ? .title3.bold() : .largeTitle.bold())
            Text(L.t("widget.record")).font(expanded ? .headline : .title3.bold())
            if expanded {
                HStack(spacing: 5) {
                    ForEach(1...5, id: \.self) { level in
                        Link(destination: MoodWidgetRoute.home(level).url) {
                            Text(String(repeating: "·", count: level)).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(level < 4 ? .black : .white).frame(maxWidth: .infinity)
                                .frame(height: family == .systemLarge ? 48 : 30)
                                .background(colors[level - 1], in: RoundedRectangle(cornerRadius: 7))
                        }.accessibilityLabel(Text(L.mood(level)))
                    }
                }
            }
        }.foregroundStyle(colors[4]).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .containerBackground(for: .widget) { colors[0] }
            .widgetURL(expanded ? MoodWidgetRoute.home(nil).url : MoodWidgetRoute.basic.url)
    }
}

private struct LockLauncher: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "calendar.badge.plus").font(.system(size: 23, weight: .semibold))
                }
            } else {
                Label(L.t("widget.record"), systemImage: "calendar.badge.plus").font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.accessibilityLabel(Text(L.t("widget.record")))
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(MoodWidgetRoute.lockScreen.url)
    }
}

private struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MoodCal.Today", provider: LauncherTimeline()) { _ in HomeLauncher(expanded: false) }
            .configurationDisplayName(Text(L.t("widget.record")))
            .description(Text(L.t("widget.description")))
            .supportedFamilies([.systemSmall])
    }
}

private struct QuickMoodWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MoodCal.QuickMood", provider: LauncherTimeline()) { _ in HomeLauncher(expanded: true) }
            .configurationDisplayName(Text(L.t("widget.quick")))
            .description(Text(L.t("widget.quickDescription")))
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct LockMoodWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MoodCal.LockMood", provider: LauncherTimeline()) { _ in LockLauncher() }
            .configurationDisplayName(Text(L.t("widget.record")))
            .description(Text(L.t("widget.description")))
            .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

@main
struct MoodWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        QuickMoodWidget()
        LockMoodWidget()
    }
}

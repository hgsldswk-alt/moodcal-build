import SwiftUI
import StoreKit
import UIKit

@main
@MainActor
struct MoodCalApp: App {
    var body: some Scene { WindowGroup { HomeView().preferredColorScheme(.light) } }
}

enum HomeSheet: Identifiable {
    case settings, importPalette, edit(MoodEntry), note(MoodEntry), card(Int?), historyManagement, paywall
    var id: String {
        switch self {
        case .settings: return "settings"
        case .importPalette: return "importPalette"
        case .edit(let entry): return "edit-" + entry.id.uuidString
        case .note(let entry): return "note-" + entry.id.uuidString
        case .card: return "card"
        case .historyManagement: return "historyManagement"
        case .paywall: return "paywall"
        }
    }
}

@MainActor
struct HomeView: View {
    @StateObject private var model = MoodModel()
    @State private var sheet: HomeSheet?
    @StateObject private var premium = PremiumPrompt()
    @State private var widgetRoute: MoodWidgetRoute?
    @State private var widgetMood: Int?
    @Environment(\.scenePhase) private var phase
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        ZStack {
            switch model.firstOpenPaywall {
            case .checking:
                ProgressView().tint(Paper.green).accessibilityLabel(Text(L.t("home.loading")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Paper.background.ignoresSafeArea())
            case .offer:
                Paywall(model: model, continueFree: model.finishFirstOpenPaywall)
            case .finished:
                home
            }
        }
        .task { await model.startEntitlements() }
        .onChange(of: model.entitlement.purchasedPro) { _, purchased in
            if purchased { model.finishFirstOpenPaywall() }
        }
        .onOpenURL { url in
            guard let route = MoodWidgetRoute(url: url) else { return }
            widgetRoute = route
            openWidget()
        }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L.t("app.name")).font(.system(.largeTitle, design: .serif).weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton(symbol: "slider.horizontal.3", title: "settings.title", id: "home.settings") { sheet = .settings }
                }
                entryPanel
                HStack(alignment: .top, spacing: 16) { transferActions }
                    .font(.footnote.weight(.semibold)).buttonStyle(.borderless)
                calendarPanel
                records
                if model.hasHiddenEntries {
                    Button(L.t("history.manage")) { sheet = .historyManagement }
                        .accessibilityIdentifier("home.manageHistory").padding(.vertical, 8)
                }
                if Launch.has("-clock-controls") {
                    Button(L.t("test.nextDay")) { Task { await model.advanceDemoDay() } }.accessibilityIdentifier("test.nextDay")
                }
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        .foregroundStyle(Paper.ink).background(Paper.background.ignoresSafeArea()).tint(Paper.green)
        .task {
            await model.start()
            await model.scheduleReminder()
            if Launch.has("-paywall") { sheet = .paywall }
        }
        .reviewAfterCoreAction(when: reviewHome, alreadyRequested: model.reviewedThisVersion) { requestReview(); model.markReviewRequested() }
        .task { await model.startClock() }
        .onChange(of: phase) { _, value in
            if value == .active { Task { await model.clockChanged(); await model.scheduleReminder() } }
        }
        .onChange(of: model.hasPro) { _, _ in
            model.recheckAccess()
            Task { await model.scheduleExtraReminder() }
        }
        .onChange(of: model.entitlement.purchasedPro) { _, _ in Task { await model.scheduleExtraReminder() } }
        .onChange(of: model.today) { _, _ in model.recheckAccess() }
        .onChange(of: model.proWaiting) { _, _ in openWidget() }
        .onChange(of: model.ready) { _, _ in openWidget() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await model.clockChanged(); await model.scheduleReminder() }
        }
        .sheet(item: $sheet, onDismiss: { model.shareRequested = false; openWidget() }) { destination in
            switch destination {
            case .settings: SettingsView(model: model)
            case .importPalette: PaletteImport(model: model)
            case .edit(let entry): EditView(model: model, entry: entry)
            case .note(let entry): NoteView(model: model, entry: entry)
            case .card(let milestone): CardPreview(model: model, month: model.month, milestone: milestone)
            case .historyManagement: HiddenRecordsView(model: model)
            case .paywall: Paywall(model: model)
            }
        }
        .premiumPrompt(premium, model: model)
    }

    private func openWidget() {
        guard model.ready, !model.proWaiting, let route = widgetRoute else { return }
        if sheet != nil { sheet = nil; return }
        widgetRoute = nil
        widgetMood = nil
        if route == .basic { model.goToday(); return }
        let feature: PremiumFeature = route == .lockScreen ? .lockWidget : .homeWidget
        premium.request(feature, model: model) {
            Task {
                await model.use(feature) {
                    model.goToday()
                    if case .home(let level) = route { widgetMood = level }
                    return true
                }
            }
        }
    }

    private var reviewHome: Bool {
        sheet == nil && model.ready && !model.working && model.error == nil && model.milestone == nil
            && model.shareRequest == nil && !model.canUndo
    }

    @ViewBuilder
    private var transferActions: some View {
        Button { sheet = .importPalette } label: {
            Text(L.t("palette.import")).frame(minHeight: 44).contentShape(Rectangle())
        }
            .accessibilityIdentifier("home.importPalette")
        BackupRestoreButton(model: model, identifier: "home.restore")
    }

    private var entryPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Days.format(model.target, "MMMMdEEE")).font(.footnote.weight(.semibold)).accessibilityIdentifier("home.target")
                Spacer()
                if model.selected != nil || model.browseMonth != nil {
                    Button(L.t("home.today")) { widgetMood = nil; model.goToday() }.font(.footnote.bold()).frame(minHeight: 44).accessibilityIdentifier("home.today")
                }
            }
            Text(L.t(model.selected == nil ? "home.question" : "home.pastQuestion"))
                .font(.system(.title2, design: .serif).weight(.semibold)).accessibilityAddTraits(.isHeader)
            MoodButtons(palette: model.palette, selected: widgetMood ?? model.daily[model.target]?.level, prefix: "mood") { level in
                widgetMood = nil
                if !model.canAddEntry || (!model.hasPro && model.target < model.earliestDay) { premium.paywall = true }
                else { Task { await model.record(level) } }
            }.disabled(!model.ready || model.working || model.proWaiting || model.target > model.today)
            if let error = model.error {
                HStack {
                    Text(L.t(error)).accessibilityIdentifier("home.error")
                    Spacer()
                    if model.canRetry {
                        Button { Task { await model.retryWrite() } } label: {
                            Text(L.t("action.retry")).frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityIdentifier("home.retry")
                    } else { Button(L.t("action.close")) { model.dismissError() }.accessibilityIdentifier("home.dismissError") }
                }.font(.footnote)
            } else if let saved = model.saved, saved.dayKey == model.target {
                ViewThatFits(in: .horizontal) {
                    HStack { savedLabel(saved); Spacer(minLength: 3); savedActions(saved) }
                    VStack(alignment: .leading, spacing: 0) { savedLabel(saved); savedActions(saved) }
                }
            } else {
                Text(L.t(model.ready ? "home.tip" : "home.loading")).font(.footnote).foregroundStyle(Paper.muted).frame(minHeight: 28)
            }
            if let milestone = model.milestone {
                HStack {
                    Button {
                        sheet = .card(milestone); model.milestone = nil
                    } label: {
                        Text(L.f("milestone.prompt", milestone)).frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("home.milestone")
                    Spacer()
                    IconButton(symbol: "xmark", title: "action.close", id: "milestone.dismiss") { model.milestone = nil }
                }.font(.footnote.weight(.semibold))
            }
        }.padding(12).background(Paper.surface, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Paper.border))
    }

    private func savedLabel(_ entry: MoodEntry) -> some View {
        Label(L.f("home.saved", L.mood(entry.level)), systemImage: "checkmark").font(.footnote.weight(.semibold))
            .accessibilityIdentifier("home.saved")
    }

    private func savedActions(_ entry: MoodEntry) -> some View {
        HStack(spacing: 8) {
            if model.canUndo {
                Button { Task { await model.undo() } } label: {
                    Text(L.t("action.undo")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("home.undo")
            }
            Button { sheet = .note(entry) } label: {
                Text(L.t("note.add")).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("home.note")
        }.font(.footnote.weight(.semibold)).disabled(model.working)
    }

    private var calendarPanel: some View {
        let month = model.month
        let monthsToday = Days.month(model.today)
        let entries = model.entries(in: month)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(Days.format(month + "-01", "yMMMM")).font(.title2.bold()).accessibilityIdentifier("calendar.month")
                Spacer()
                IconButton(symbol: "chevron.left", title: "calendar.previous", id: "calendar.previous") { browse(Days.shift(month, -1)) }
                    .disabled(model.proWaiting || Days.shift(month, -1) == month)
                IconButton(symbol: "chevron.right", title: "calendar.next", id: "calendar.next") { browse(Days.shift(month, 1)) }
                    .disabled(month >= monthsToday).opacity(month >= monthsToday ? 0.45 : 1)
            }
            MonthGrid(month: month, today: model.today, selected: model.target, latest: model.daily, counts: model.counts,
                      palette: model.palette, prefix: "day", lockedBefore: model.canRead(month + "-01") ? nil : model.earliestDay) { day in
                guard model.canRead(day) else {
                    premium.request(.history, model: model) { Task { await model.sampleHistory(month: month, day: day) } }
                    return
                }
                let canPrompt = model.saved == nil && model.daily[day] != nil
                widgetMood = nil
                model.select(day)
                if day < model.today && canPrompt && reviewHome && phase == .active {
                    model.requestCalendarReview { requestReview() }
                }
            }.disabled(model.working || !model.ready || model.proWaiting)
            Divider()
            HStack {
                Text(L.f("calendar.count", entries.count)).font(.footnote).accessibilityIdentifier("calendar.count")
                Spacer()
                Button { model.shareRequested = false; sheet = .card(nil) } label: {
                    Label(L.t("share.make"), systemImage: "square.and.arrow.up").font(.footnote.weight(.semibold)).frame(minHeight: 44)
                }.accessibilityIdentifier("home.share").disabled(!model.ready || model.working || entries.isEmpty)
            }
        }
    }

    private func browse(_ month: String) {
        if model.canBrowse(month) { model.browse(month) }
        else { premium.request(.history, model: model) { Task { await model.sampleHistory(month: month) } } }
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 6) {
            let entries = model.entries(for: model.target)
            if !entries.isEmpty {
                Text(L.t("entry.list")).font(.footnote.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    let mood = L.mood(entry.level)
                    let time = Days.clock(entry.minuteOfDay)
                    let labelParts = [mood, entry.note ?? "", time]
                    Button { sheet = .edit(entry) } label: {
                        HStack {
                            Circle().fill(Paper.color(model.palette.colors[entry.level - 1])).frame(width: 9, height: 9)
                            VStack(alignment: .leading) {
                                Text(mood).font(.subheadline.weight(.semibold))
                                if let note = entry.note, !note.isEmpty { Text(note).font(.footnote).lineLimit(2) }
                            }
                            Spacer()
                            Text(time).font(.footnote.monospacedDigit())
                            Image(systemName: "chevron.right").font(.caption2)
                        }.padding(.horizontal, 10).frame(minHeight: 44)
                            .background(Paper.surface, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Paper.border))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: labelParts.filter { !$0.isEmpty }.joined(separator: ", ")))
                        .accessibilityIdentifier("entry.\(index)")
                }
            }
        }
    }
}

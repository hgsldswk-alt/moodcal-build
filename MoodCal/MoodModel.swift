import SwiftUI
import StoreKit
import UserNotifications

enum ShareRoute: Equatable { case card, history, palette }

struct ShareRequest: Equatable {
    let files: [URL]
    let route: ShareRoute
}

enum FirstOpenPaywall: Equatable { case checking, offer, finished }

@MainActor
final class MoodModel: ObservableObject {
    private static let proID = "com.hgsldswk.moodcal.pro"
    private static let legacyTrialID = "com.hgsldswk.moodcal.trial"

    @Published private(set) var history = MoodHistory()
    @Published private var index = MoodIndex()
    @Published private(set) var ready = false
    @Published private(set) var working = false
    @Published private(set) var today = Days.key(Launch.now)
    @Published var selected: String?
    @Published var browseMonth: String?
    @Published var error: String?
    @Published private(set) var saved: MoodEntry?
    @Published private(set) var canUndo = false
    @Published var milestone: Int?
    @Published private(set) var entitlement = Entitlement()
    @Published private(set) var entitlementReady = false
    @Published private(set) var firstOpenPaywall: FirstOpenPaywall =
        Launch.checksFirstOpenPaywall(arguments: Launch.args) ? .checking : .finished
    @Published private(set) var proProduct: Product?
    @Published var storeBusy = false
    @Published private var purchaseStatus: String?
    @Published var reminderStatus: String?
    @Published var shareRequested = false
    @Published var shareRequest: ShareRequest?
    @Published private var samples = PremiumSamples()
    @Published private var retainedEntries: Set<UUID> = []
    @Published private var sampledMonth: String?

    private let store = MoodStore(url: MoodStore.location(testing: Launch.testing))
    private let vault = EntitlementVault()
    private var undoTask: Task<Void, Never>?
    private var transactionTask: Task<Void, Never>?
    private var extraReminderTask: Task<Void, Never>?
    private var startingEntitlements = false
    private var resetProcessed = false
    private var retry: (() async -> Void)?
    private var priorDays = 0
    private var ratingAsked = false
    private var demoOffset = 0
    private var sampling: Set<PremiumFeature> = []
    private let samplesKey = Launch.testing ? "moodcal.test.samples" : "moodcal.samples"
    private let retainedKey = Launch.testing ? "moodcal.test.retained" : "moodcal.retained"
    private let firstOpenPaywallKey = Launch.testing ? "moodcal.test.firstOpenPaywallSeen" : "moodcal.firstOpenPaywallSeen"

    var now: Date { Launch.now.addingTimeInterval(Double(demoOffset) * 86_400) }
    var target: String { selected ?? today }
    var month: String { browseMonth ?? Days.month(target) }
    var hasPro: Bool { Launch.isFree || (entitlementReady && !Launch.has("-expired") && entitlement.hasPro(at: now)) }
    var proWaiting: Bool { !Launch.isFree && !entitlementReady }
    var showPlans: Bool { !Launch.isFree && !Launch.has("-demo-store") }
    var storeStatus: String? { purchaseStatus ?? (entitlement.purchasedPro ? "store.unlocked" : nil) }
    var canRetry: Bool { retry != nil }
    var palette: MoodPalette { history.preferences.palette }
    var legacyPremiumDays: Int {
        guard !Launch.isFree && hasPro && !entitlement.purchasedPro else { return 0 }
        return entitlement.remainingDays(at: now)
    }
    var earliestDay: String { FreePlan.earliestDay(through: today) }
    var canAddEntry: Bool { FreePlan.allowsAdding(1, to: history.entries.count, hasPro: hasPro) }
    var daily: [String: MoodEntry] {
        if hasPro { return index.latest }
        let earliest = earliestDay
        return index.latest.filter { $0.key >= earliest || Days.month($0.key) == sampledMonth }
    }
    var counts: [String: Int] {
        if hasPro { return index.counts }
        let earliest = earliestDay
        return index.counts.filter { $0.key >= earliest || Days.month($0.key) == sampledMonth }
    }
    var recordedMonths: [String] { index.byMonth.keys.sorted() }
    var hasHiddenEntries: Bool {
        guard !hasPro else { return false }
        let earliest = earliestDay
        return index.byDay.keys.contains { $0 < earliest }
    }
    var hiddenEntries: [MoodEntry] {
        guard !hasPro else { return [] }
        let earliest = earliestDay
        return history.entries.filter { $0.dayKey < earliest }.sorted { $0.dayKey > $1.dayKey }
    }

    func canRead(_ day: String) -> Bool { hasPro || day >= earliestDay || sampledMonth == Days.month(day) }
    func canManage(_ entry: MoodEntry) -> Bool { canRead(entry.dayKey) || retainedEntries.contains(entry.id) }
    func canRestore(_ count: Int) -> Bool { FreePlan.allowsAdding(count, to: history.entries.count, hasPro: hasPro) }
    func canBrowse(_ month: String) -> Bool { hasPro || month >= Days.month(earliestDay) || sampledMonth == month }

    func access(to feature: PremiumFeature) -> PremiumAccess {
        samples.access(to: feature, ready: ready && !proWaiting, hasPro: hasPro)
    }

    @discardableResult
    func use(_ feature: PremiumFeature, perform: () async -> Bool) async -> Bool {
        switch access(to: feature) {
        case .included: return await perform()
        case .sample:
            guard sampling.insert(feature).inserted else { return false }
            defer { sampling.remove(feature) }
            guard await perform() else { return false }
            samples.consume(feature)
            UserDefaults.standard.set(samples.used.sorted(), forKey: samplesKey)
            return true
        case .locked, .loading: return false
        }
    }

    func retainExistingEntries() {
        guard ready, !proWaiting, !hasPro, history.entries.count > FreePlan.entryLimit else { return }
        let ids = Set(history.entries.map(\.id))
        guard !ids.isSubset(of: retainedEntries) else { return }
        retainedEntries.formUnion(ids)
        UserDefaults.standard.set(retainedEntries.map(\.uuidString).sorted(), forKey: retainedKey)
    }

    func start() async {
        if !ready && !working {
            working = true
            defer { working = false }
            do {
                if Launch.has("-reset") && !resetProcessed {
                    let url = MoodStore.location(testing: true).deletingLastPathComponent()
                    try await Task.detached {
                        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                    }.value
                    UserDefaults.standard.removeObject(forKey: samplesKey)
                    UserDefaults.standard.removeObject(forKey: retainedKey)
                    resetProcessed = true
                }
                samples = PremiumSamples(used: UserDefaults.standard.stringArray(forKey: samplesKey) ?? [])
                retainedEntries = Set((UserDefaults.standard.stringArray(forKey: retainedKey) ?? []).compactMap(UUID.init(uuidString:)))
                var loaded = try await store.load()
                if Launch.has("-seed") && loaded.entries.isEmpty {
                    let seed = Self.demo()
                    try await store.save(from: loaded, to: seed)
                    loaded = seed
                }
                let snapshot = loaded
                index = await Task.detached { MoodIndex(snapshot) }.value
                history = loaded
                priorDays = index.latest.count
                ready = true
                retainExistingEntries()
                error = nil
                retry = nil
            } catch {
                self.error = "error.open"
                retry = { [weak self] in await self?.start() }
            }
        }
    }

    func startEntitlements() async {
        guard !entitlementReady && !startingEntitlements else { return }
        startingEntitlements = true
        defer { startingEntitlements = false }
        let launchedAt = now
        let stored = Launch.testing ? nil : await vault.load()
        let defaults = UserDefaults.standard
        let reset = Launch.has("-reset")
        if reset { defaults.removeObject(forKey: firstOpenPaywallKey) }
        let database = MoodStore.location(testing: Launch.testing)
        let canOffer = firstOpenPaywall == .checking && !defaults.bool(forKey: firstOpenPaywallKey)
            && stored == nil && (reset || !FileManager.default.fileExists(atPath: database.path))
        if !canOffer && firstOpenPaywall == .checking { firstOpenPaywall = .finished }

        entitlement = stored ?? Entitlement(firstOpen: launchedAt)
        if Launch.has("-purchased-pro") { entitlement.verifyPurchase(revoked: false) }
        entitlement.observe(launchedAt, free: Launch.isFree)
        let useStore = !Launch.isFree && !Launch.testing
        if useStore && canOffer { await refreshPurchases() }
        if canOffer {
            let shouldOffer = !entitlement.purchasedPro && entitlement.trialClaimedAt == nil
            if shouldOffer { defaults.set(true, forKey: firstOpenPaywallKey) }
            firstOpenPaywall = shouldOffer ? .offer : .finished
        }
        await persistEntitlement()
        entitlementReady = true
        retainExistingEntries()
        guard useStore else { return }
        transactionTask = Task { [weak self] in
            for await result in StoreKit.Transaction.updates { await self?.apply(result, finish: true) }
        }
        if !canOffer { await refreshPurchases() }
    }

    func finishFirstOpenPaywall() {
        if firstOpenPaywall == .offer { firstOpenPaywall = .finished }
    }

    private func persistEntitlement() async {
        guard !Launch.testing else { return }
        await vault.save(entitlement)
    }

    func clockChanged() async {
        today = Days.key(now)
        if entitlementReady {
            var updated = entitlement
            updated.observe(now, free: Launch.isFree)
            if updated != entitlement { entitlement = updated; await persistEntitlement() }
        }
    }

    func startClock() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            let prior = today
            await clockChanged()
            if prior != today { await scheduleReminder() }
        }
    }

    func advanceDemoDay() async {
        guard Launch.has("-clock-controls") else { return }
        demoOffset += 1
        await clockChanged()
    }

    private static func demo() -> MoodHistory {
        let month = Days.month(Days.key(Launch.now))
        let sample = [1: 3, 2: 4, 3: 2, 4: 3, 5: 4, 7: 5, 8: 3, 9: 2, 10: 4, 12: 2, 13: 1, 14: 4, 16: 3, 17: 5, 18: 4]
        let entries = sample.map { day, level in
            MoodEntry(dayKey: month + String(format: "-%02d", day), level: level, now: Launch.now)
        }
        var preferences = Preferences()
        preferences.milestones = [7]
        return MoodHistory(entries: entries, preferences: preferences)
    }

    @discardableResult
    private func commit(_ next: MoodHistory, celebrate: Bool = false, retryAction: (() async -> Void)? = nil) async -> Bool {
        guard ready && !working else { return false }
        working = true
        defer { working = false }
        var proposed = next
        let snapshot = proposed
        let index = await Task.detached { MoodIndex(snapshot) }.value
        let hits = celebrate ? [7, 30].filter { index.latest.count >= $0 && !proposed.preferences.milestones.contains($0) } : []
        proposed.preferences.milestones.formUnion(hits)
        do {
            try await store.save(from: history, to: proposed)
            history = proposed
            self.index = index
            if let hit = hits.last { milestone = hit }
            retry = nil
            error = nil
            return true
        } catch {
            self.error = "error.write"
            retry = retryAction
            return false
        }
    }

    func retryWrite() async { await retry?() }
    func dismissError() { error = nil; retry = nil }

    func entries(for day: String) -> [MoodEntry] {
        canRead(day) ? index.byDay[day] ?? [] : []
    }

    func entries(in month: String, complete: Bool = false) -> [MoodEntry] {
        (index.byMonth[month] ?? []).filter { complete || canRead($0.dayKey) }
    }

    func record(_ level: Int) async {
        let timestamp = now
        let date = selected ?? Days.key(timestamp)
        guard date <= Days.key(timestamp) else { return }
        await add(MoodEntry(dayKey: date, level: level, now: timestamp))
    }

    private func add(_ entry: MoodEntry) async {
        guard !proWaiting, canAddEntry, hasPro || entry.dayKey >= earliestDay else { return }
        var next = history
        next.entries.append(entry)
        guard await commit(next, celebrate: true, retryAction: { [weak self] in await self?.add(entry) }) else { return }
        if selected == nil { browseMonth = nil; today = Days.key(now) }
        saved = entry
        CoreReview.shared.record()
        canUndo = true
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Launch.has("-hold-undo") ? 15 : 3)) } catch { return }
            self?.canUndo = false
        }
    }

    func undo() async {
        guard canUndo, let saved else { return }
        await delete(saved)
    }

    func goToday() { selected = nil; browseMonth = nil; sampledMonth = nil; saved = nil; canUndo = false }

    func browse(_ month: String) {
        if sampledMonth != month { sampledMonth = nil }
        if selected.map(Days.month) != month { selected = nil; saved = nil; canUndo = false }
        browseMonth = month
    }

    func sampleHistory(month: String, day: String? = nil) async {
        await use(.history) {
            if !hasPro { sampledMonth = month }
            if let day { select(day) } else { browse(month) }
            return true
        }
    }

    func recheckAccess() {
        retainExistingEntries()
        if !canBrowse(month) || !canRead(target) { goToday() }
    }

    func select(_ day: String) {
        guard canRead(day) else { return }
        if day == today { goToday(); return }
        if sampledMonth != Days.month(day) { sampledMonth = nil }
        selected = day
        browseMonth = Days.month(day)
        saved = nil
        canUndo = false
    }

    func edit(_ entry: MoodEntry) async -> Bool {
        guard entry.dayKey <= Days.key(now), let index = history.entries.firstIndex(where: { $0.id == entry.id }),
              canManage(history.entries[index]) else { return false }
        var entry = entry
        entry.updatedAt = now
        let edited = entry
        var next = history
        next.entries[index] = edited
        let success = await commit(next, celebrate: true, retryAction: { [weak self] in _ = await self?.edit(edited) })
        if success && saved?.id == edited.id { saved = edited }
        return success
    }

    func delete(_ entry: MoodEntry) async {
        var next = history
        next.entries.removeAll { $0.id == entry.id }
        if await commit(next, retryAction: { [weak self] in await self?.delete(entry) }), saved?.id == entry.id {
            saved = nil
            canUndo = false
        }
    }

    func restore(_ backup: MoodBackup) async -> Bool {
        let current = history
        let merged = await Task.detached {
            var result = current
            result.merge(backup)
            return result
        }.value
        guard history == current else { return await restore(backup) }
        guard !proWaiting, canRestore(merged.entries.count - current.entries.count) else { return false }
        var next = merged
        if !hasPro {
            next.preferences.active = current.preferences.active
        }
        let success = await commit(next, retryAction: { [weak self] in _ = await self?.restore(backup) })
        if success { await scheduleReminder() }
        return success
    }

    func setPalette(_ palette: MoodPalette?) async -> Bool {
        if let palette {
            return await use(.palette) { await savePalette(palette) }
        }
        return await savePalette(nil)
    }

    private func savePalette(_ palette: MoodPalette?) async -> Bool {
        var next = history
        if let palette {
            guard palette.valid else { error = "error.invalid"; return false }
            if let existing = next.preferences.palettes.firstIndex(where: { $0.id == palette.id }) { next.preferences.palettes[existing] = palette }
            else { next.preferences.palettes.append(palette) }
        }
        next.preferences.active = palette?.id
        return await commit(next, retryAction: { [weak self] in _ = await self?.setPalette(palette) })
    }

    var reviewVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1" }
    var legacyReviewVersion: String { String(reviewVersion.split(separator: ".").first ?? "1") }
    var reviewedThisVersion: Bool {
        let recorded = history.preferences.ratedVersion
        return recorded == reviewVersion || recorded == legacyReviewVersion
    }

    func requestCalendarReview(_ request: () -> Void) {
        guard !Launch.testing, !ratingAsked, !working, error == nil, saved == nil, milestone == nil, shareRequest == nil,
              !reviewedThisVersion, index.latest.count >= 7, priorDays >= 7,
              history.preferences.canRequestRating(now: now, version: legacyReviewVersion),
              CoreReview.shared.attempt(request) else { return }
        markReviewRequested()
    }

    func markReviewRequested() {
        ratingAsked = true
        var next = history
        next.preferences.ratedAt = now
        next.preferences.ratedVersion = reviewVersion
        Task { _ = await commit(next) }
    }

    func setReminder(_ enabled: Bool, minute: Int) async {
        var next = history
        next.preferences.reminder = enabled
        next.preferences.reminderMinute = minute
        if await commit(next) { await scheduleReminder(prompt: enabled) }
    }

    func scheduleReminder(prompt: Bool = false) async {
        await scheduleDailyReminder(prompt: prompt)
        await scheduleExtraReminder()
    }

    private func scheduleDailyReminder(prompt: Bool) async {
        if Launch.has("-deny-notifications") {
            reminderStatus = history.preferences.reminder ? "reminder.denied" : nil
            return
        }
        guard !Launch.testing else { return }
        let center = UNUserNotificationCenter.current()
        let preferences = history.preferences
        center.removePendingNotificationRequests(withIdentifiers: ["mood.daily"])
        reminderStatus = nil
        guard preferences.reminder else { return }
        do {
            let allowed = try await notificationAllowed(center, prompt: prompt)
            guard history.preferences.reminder == preferences.reminder,
                  history.preferences.reminderMinute == preferences.reminderMinute else { return }
            guard allowed else { reminderStatus = "reminder.denied"; return }
            let content = UNMutableNotificationContent()
            content.body = L.t("reminder.body")
            let parts = DateComponents(hour: preferences.reminderMinute / 60, minute: preferences.reminderMinute % 60)
            try await center.add(UNNotificationRequest(identifier: "mood.daily", content: content,
                                                       trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)))
        } catch { reminderStatus = "reminder.error" }
    }

    func setExtraReminder(minute: Int?) async -> Bool {
        if hasPro {
            var next = history
            next.preferences.extraReminderMinute = minute
            guard await commit(next) else { return false }
            await scheduleExtraReminder(prompt: minute != nil)
            return true
        }
        guard let minute else { return false }
        return await use(.extraReminder) {
            if Launch.has("-deny-notifications") { reminderStatus = "reminder.denied"; return false }
            if Launch.testing { return true }
            let center = UNUserNotificationCenter.current()
            do {
                guard try await notificationAllowed(center, prompt: true) else { reminderStatus = "reminder.denied"; return false }
                try await addExtraNotifications(center, minute: minute, until: .distantFuture, limit: 1, prefix: "mood.sample")
                reminderStatus = nil
                return true
            } catch { reminderStatus = "reminder.error"; return false }
        }
    }

    func scheduleExtraReminder(prompt: Bool = false) async {
        guard !Launch.testing, !proWaiting else { return }
        let previous = extraReminderTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.syncExtraReminder(prompt: prompt)
        }
        extraReminderTask = task
        await task.value
    }

    private func syncExtraReminder(prompt: Bool) async {
        let center = UNUserNotificationCenter.current()
        let prefix = "mood.extra"
        let ids = [prefix] + (0..<30).map { "\(prefix).\($0)" }
        guard hasPro, let minute = history.preferences.extraReminderMinute else {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            return
        }
        do {
            let allowed = try await notificationAllowed(center, prompt: prompt)
            guard hasPro, history.preferences.extraReminderMinute == minute else { return }
            guard allowed else {
                if prompt { reminderStatus = "reminder.denied" }
                return
            }
            center.removePendingNotificationRequests(withIdentifiers: ids + ["mood.sample.0"])
            if Launch.isFree || entitlement.purchasedPro {
                let parts = DateComponents(hour: minute / 60, minute: minute % 60)
                try await center.add(extraNotification(id: prefix, parts: parts, repeats: true))
            } else {
                try await addExtraNotifications(center, minute: minute, until: entitlement.trialEnd, limit: 30, prefix: prefix)
            }
        } catch { reminderStatus = "reminder.error" }
    }

    private func notificationAllowed(_ center: UNUserNotificationCenter, prompt: Bool) async throws -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return prompt ? try await center.requestAuthorization(options: [.alert, .sound]) : false
        case .denied: return false
        default: return true
        }
    }

    private func addExtraNotifications(_ center: UNUserNotificationCenter, minute: Int, until end: Date,
                                       limit: Int, prefix: String) async throws {
        let calendar = Days.calendar()
        let clock = DateComponents(hour: minute / 60, minute: minute % 60)
        var after = now
        for index in 0..<limit {
            guard let date = calendar.nextDate(after: after, matching: clock, matchingPolicy: .nextTime), date < end else { break }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            try await center.add(extraNotification(id: "\(prefix).\(index)", parts: parts, repeats: false))
            after = date
        }
    }

    private func extraNotification(id: String, parts: DateComponents, repeats: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.body = L.t("reminder.body")
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: repeats))
    }

    func requestShare(_ files: [URL], route: ShareRoute) {
        if Launch.testing {
            shareRequested = true
            Task.detached {
                for folder in Set(files.map { $0.deletingLastPathComponent() }) { try? FileManager.default.removeItem(at: folder) }
            }
        } else { shareRequest = ShareRequest(files: files, route: route) }
    }

    func loadProProduct() async {
        guard !Launch.isFree && !Launch.testing && !entitlement.purchasedPro && proProduct == nil else { return }
        do {
            proProduct = try await Product.products(for: [Self.proID]).first
            if proProduct == nil { purchaseStatus = "store.unavailable" }
        }
        catch { purchaseStatus = "store.unavailable" }
    }

    private func apply(_ result: VerificationResult<StoreKit.Transaction>, finish: Bool = false) async {
        guard case .verified(let transaction) = result, transaction.productType == .nonConsumable else { return }
        let before = entitlement
        switch transaction.productID {
        case Self.proID: entitlement.verifyPurchase(revoked: transaction.revocationDate != nil)
        case Self.legacyTrialID: entitlement.verifyTrial(transaction.originalPurchaseDate, revoked: transaction.revocationDate != nil)
        default: return
        }
        if before != entitlement { await persistEntitlement() }
        if finish { await transaction.finish() }
    }

    private func refreshPurchases(authoritative: Bool = false) async {
        if let pro = await StoreKit.Transaction.latest(for: Self.proID) { await apply(pro) }
        else if authoritative { entitlement.purchasedPro = false; await persistEntitlement() }
        if let trial = await StoreKit.Transaction.latest(for: Self.legacyTrialID) { await apply(trial) }
    }

    func purchasePro() async {
        guard !storeBusy && !Launch.isFree && entitlementReady && !entitlement.purchasedPro else { return }
        storeBusy = true
        purchaseStatus = nil
        defer { storeBusy = false }
        await loadProProduct()
        guard let product = proProduct else { purchaseStatus = "store.unavailable"; return }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified = result else { purchaseStatus = "store.failed"; return }
                await apply(result, finish: true)
                purchaseStatus = "store.unlocked"
            case .pending: purchaseStatus = "store.pending"
            case .userCancelled: break
            @unknown default: purchaseStatus = "store.failed"
            }
        } catch { purchaseStatus = "store.failed" }
    }

    func restorePurchases() async {
        guard !storeBusy && !Launch.isFree && entitlementReady else { return }
        if Launch.testing { purchaseStatus = "store.restoreEmpty"; return }
        storeBusy = true
        purchaseStatus = nil
        defer { storeBusy = false }
        do {
            try await AppStore.sync()
            await refreshPurchases(authoritative: true)
            if entitlement.purchasedPro { purchaseStatus = "store.unlocked" }
            else if entitlement.trialClaimedAt != nil && legacyPremiumDays > 0 { purchaseStatus = "store.restoredLegacy" }
            else { purchaseStatus = "store.restoreEmpty" }
        } catch { purchaseStatus = "store.failed" }
    }
}

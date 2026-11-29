import SwiftUI
import StoreKit

struct PremiumSettingsCard: View {
    let remaining: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.headline)
                    .frame(width: 40, height: 40).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.t("store.title")).font(.headline)
                    Text(remaining > 0 ? L.f("store.legacyRemaining", remaining) : L.t("store.buy"))
                        .font(.footnote).foregroundStyle(Paper.color("E2F0E5"))
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.footnote.bold()).accessibilityHidden(true)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white).background(premiumGradient, in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain).accessibilityIdentifier("settings.pro")
    }
}

private var premiumGradient: LinearGradient {
    LinearGradient(colors: [Paper.color("194B3A"), Paper.color("2F6D54")], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct Paywall: View {
    @ObservedObject var model: MoodModel
    var continueFree: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size

    private var buyTitle: String {
        let price = model.proProduct?.displayPrice ?? (Launch.has("-paywall") ? "US$2.99" : nil)
        return price.map { L.f("store.buyPrice", $0) } ?? L.t("store.buy")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                benefits
                comparison
                if size.isAccessibilitySize { purchase }
            }.padding(.horizontal, 18).padding(.vertical, 12)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let continueFree {
                Button(action: continueFree) {
                    Label(L.t("store.continueFree"), systemImage: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Paper.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Paper.border).allowsHitTesting(false))
                }.buttonStyle(.plain).foregroundStyle(Paper.ink)
                    .accessibilityIdentifier("store.continueFree").disabled(model.storeBusy)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, alignment: .trailing).background(Paper.background)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !size.isAccessibilitySize { purchase.padding(.horizontal, 18) }
        }
        .background(Paper.background.ignoresSafeArea()).foregroundStyle(Paper.ink).tint(Paper.green)
        .interactiveDismissDisabled(model.storeBusy)
        .task { await model.loadProProduct() }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles").font(.title3.weight(.semibold)).accessibilityHidden(true)
                if continueFree == nil {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.footnote.bold()).frame(width: 44, height: 44)
                            .background(.white.opacity(0.15), in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel(Text(L.t("action.close"))).accessibilityIdentifier("sheet.close")
                        .disabled(model.storeBusy)
                }
            }
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L.t("store.title")).font(.system(.title, design: .serif).bold()).accessibilityAddTraits(.isHeader)
                    Text(L.t("store.hero")).font(.subheadline).foregroundStyle(Paper.color("E2F0E5"))
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !size.isAccessibilitySize { calendarArtwork }
            }
            if model.legacyPremiumDays > 0 {
                Text(L.f("store.legacyRemaining", model.legacyPremiumDays)).font(.footnote.weight(.semibold))
            }
        }.padding(16).foregroundStyle(.white).background(premiumGradient, in: RoundedRectangle(cornerRadius: 20))
    }

    private var calendarArtwork: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "calendar").font(.caption.bold()).padding(.bottom, 1)
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { column in
                        let colors = ["A9D1B7", "E1CD92", "E4EFE3", "85B1A6"]
                        RoundedRectangle(cornerRadius: 3).fill(Paper.color(colors[(row * 3 + column) % colors.count]))
                            .frame(width: 11, height: 11)
                    }
                }
            }
        }.padding(9).background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
            .rotationEffect(.degrees(6)).accessibilityHidden(true)
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 10) {
            benefit("store.benefitHistory", "store.benefitHistoryDetail", "calendar", "DDEDE0", "24523C")
            benefit("store.benefitInsights", "store.benefitInsightsDetail", "chart.bar.xaxis", "F3E7C8", "664A17")
            benefit("store.benefitStyle", "store.benefitStyleDetail", "paintpalette", "E9E4D8", "60442D")
            benefit("store.benefitTools", "store.benefitToolsDetail", "bell.badge", "DCEBF0", "244F5C")
        }.padding(12).background(Paper.surface, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: Paper.ink.opacity(0.07), radius: 12, y: 4)
    }

    private func benefit(_ title: String, _ detail: String, _ symbol: String, _ background: String, _ tint: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Paper.color(tint))
                .frame(width: 36, height: 36).background(Paper.color(background), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L.t(title)).font(.subheadline.weight(.semibold))
                Text(L.t(detail)).font(.footnote).foregroundStyle(Paper.muted)
            }
        }.accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 9) {
            GridRow {
                Color.clear.frame(height: 1).accessibilityHidden(true)
                Text(L.t("store.planFree")).bold()
                Text(L.t("store.planPremium")).bold().foregroundStyle(Paper.green)
            }.accessibilityAddTraits(.isHeader)
            Divider().gridCellUnsizedAxes(.horizontal)
            row("store.rowRecords", L.f("store.freeRecords", FreePlan.entryLimit), L.t("store.unlimited"))
            row("store.rowHistory", L.f("store.freeHistory", FreePlan.historyLength), L.t("store.fullHistory"))
            row("store.rowWidgets", L.t("store.freeWidget"), L.t("store.allWidgets"))
            row("store.rowReminders", L.t("store.freeReminder"), L.t("store.moreReminders"))
        }.font(.caption).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Paper.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func row(_ title: String, _ free: String, _ pro: String) -> some View {
        GridRow {
            Text(L.t(title)).fontWeight(.medium)
            Text(free).foregroundStyle(Paper.muted).accessibilityLabel(Text(L.t("store.planFree") + " " + free))
            Text(pro).fontWeight(.semibold).accessibilityLabel(Text(L.t("store.planPremium") + " " + pro))
        }
    }

    private var purchase: some View {
        VStack(spacing: 5) {
            if !model.entitlement.purchasedPro {
                Button {
                    Task { await model.purchasePro() }
                } label: {
                    Label(buyTitle, systemImage: "lock.open").font(.subheadline.bold()).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 10)
                        .foregroundStyle(.white).background(Paper.green, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).accessibilityLabel(Text(buyTitle)).accessibilityIdentifier("store.buy")
                    .disabled(model.proWaiting || model.storeBusy)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { terms; restoreButton }
                VStack(spacing: 2) { terms; restoreButton }
            }
            if let status = model.storeStatus { Text(L.t(status)).font(.footnote).accessibilityIdentifier("store.status") }
        }.padding(.top, 8).padding(.bottom, 2).frame(maxWidth: .infinity).background(Paper.background)
    }

    private var terms: some View { Text(L.t("store.noRenewal")).font(.footnote).foregroundStyle(Paper.muted) }

    private var restoreButton: some View {
        Button { Task { await model.restorePurchases() } } label: {
            Text(L.t("store.restore")).font(.footnote.weight(.semibold)).frame(minHeight: 44)
                .contentShape(Rectangle())
        }.accessibilityIdentifier("store.restore").disabled(model.proWaiting || model.storeBusy)
    }
}

import SwiftUI

@MainActor
final class PremiumPrompt: ObservableObject {
    @Published var confirmation = false
    @Published var paywall = false
    private var action: (() -> Void)?

    func request(_ feature: PremiumFeature, model: MoodModel, action: @escaping () -> Void) {
        switch model.access(to: feature) {
        case .included: action()
        case .sample:
            self.action = action
            confirmation = true
        case .locked: paywall = true
        case .loading: break
        }
    }

    func useSample() {
        let pending = action
        action = nil
        pending?()
    }

    func cancel() { action = nil }
}

private struct PremiumPromptModifier: ViewModifier {
    @ObservedObject var model: MoodModel
    @ObservedObject var prompt: PremiumPrompt

    func body(content: Content) -> some View {
        content
            .alert(L.t("premium.sampleTitle"), isPresented: $prompt.confirmation) {
                Button(L.t("premium.sampleAction")) { prompt.useSample() }
                Button(L.t("action.cancel"), role: .cancel) { prompt.cancel() }
            } message: { Text(L.t("premium.sampleMessage")) }
            .sheet(isPresented: $prompt.paywall) { Paywall(model: model) }
    }
}

extension View {
    func premiumPrompt(_ prompt: PremiumPrompt, model: MoodModel) -> some View {
        modifier(PremiumPromptModifier(model: model, prompt: prompt))
    }
}

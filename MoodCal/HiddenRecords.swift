import SwiftUI

struct HiddenRecordsView: View {
    @ObservedObject var model: MoodModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: MoodEntry?
    @State private var deleting: MoodEntry?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "history.manage") { dismiss() }.padding(.horizontal, 20).padding(.top, 12)
            List {
                if let error = model.error { Text(L.t(error)).foregroundStyle(.red) }
                ForEach(model.hiddenEntries) { entry in
                    if model.canManage(entry) {
                        Button { editing = entry } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Days.format(entry.dayKey, "yMMMd") + " · " + Days.clock(entry.minuteOfDay))
                                Text(L.mood(entry.level)).foregroundStyle(Paper.muted)
                            }
                        }.accessibilityIdentifier("history.edit.\(entry.id.uuidString)")
                    } else {
                        HStack {
                            Text(Days.format(entry.dayKey, "yMMMd"))
                            Spacer()
                            Button(role: .destructive) { deleting = entry } label: {
                                Label(L.t("action.delete"), systemImage: "trash").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }.scrollContentBackground(.hidden).disabled(model.working)
        }.background(Paper.background.ignoresSafeArea()).foregroundStyle(Paper.ink).tint(Paper.green)
            .sheet(item: $editing) { EditView(model: model, entry: $0) }
            .alert(L.t("entry.deleteConfirm"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { entry in
                Button(L.t("action.delete"), role: .destructive) { Task { await model.delete(entry) } }
                Button(L.t("action.cancel"), role: .cancel) {}
            }
    }
}

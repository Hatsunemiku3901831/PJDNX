import PJDManage
import PJDModKit
import SwiftUI

extension DevicePack: @retroactive Identifiable {}

struct ModTable: View {
    @ObservedObject var model: Manager

    private static let localTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        let rows = model.visibleMods
        Table(of: DevicePack.self, selection: $model.modsState.selection, sortOrder: $model.modsState.filter.order) {
            TableColumn(ManagerText.enabled) { row in
                Toggle(ManagerText.enabled + row.title, isOn: Binding(get: { row.enabled }, set: { value in
                    let ids = model.modsState.selection
                    model.enable(ids.contains(row.id) ? ids : [row.id], value)
                }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(ManagerText.enabled + row.title)
            }.width(42)
            TableColumn(ManagerText.name, value: \.title).width(min: 90, ideal: 155)
            TableColumn(ManagerText.author, value: \.author).width(min: 65, ideal: 90)
            TableColumn(ManagerText.version, value: \.version).width(min: 50, ideal: 65)
            TableColumn(ManagerText.imported, value: \.imported) { row in
                if !row.imported.isEmpty {
                    Text(Self.localTime.string(from: ISO8601DateFormatter().date(from: row.imported)!))
                }
            }.width(min: 110, ideal: 155)
            TableColumn(ManagerText.category) { row in Text(ManagerText.kind(row.kind)) }.width(50)
            TableColumn(ManagerText.content) { Text($0.content) }.width(min: 85, ideal: 120)
            TableColumn(ManagerText.situation) { row in
                if !row.problem.isEmpty { Label(row.problem, systemImage: "exclamationmark.triangle") }
            }.width(min: 100, ideal: 150)
        } rows: {
            if model.modsState.filter.canMove {
                ForEach(rows) { row in TableRow(row).draggable(row.id) }
                    .dropDestination(for: String.self) { target, ids in model.moveMods(Set(ids), to: target) }
            } else {
                ForEach(rows) { row in TableRow(row) }
            }
        }
        .onKeyPress(.space) {
            guard let first = model.selectedMods.first else { return .ignored }
            model.enable(model.modsState.selection, !first.enabled)
            return .handled
        }
        .onChange(of: rows.map(\.id)) { _, visible in
            model.modsState.selection.formIntersection(visible)
        }
        .overlay {
            if rows.isEmpty { Text(ManagerText.noResults).foregroundStyle(.secondary) }
        }
    }
}

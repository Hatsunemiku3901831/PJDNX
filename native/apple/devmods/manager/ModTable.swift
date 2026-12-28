import PJDManage
import PJDModKit
import SwiftUI

extension DevicePack: @retroactive Identifiable {}

// Finder may advertise both a file URL and its name as text.
private enum TableDrop: Transferable {
    case file(URL), pack(String)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in TableDrop.file(url) })
        ProxyRepresentation(importing: { (id: String) in TableDrop.pack(id) })
    }
}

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
                    .dropDestination(for: TableDrop.self, action: drop)
            } else {
                ForEach(rows) { row in TableRow(row) }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                let enable = rows.contains { ids.contains($0.id) && !$0.enabled }
                Button(enable ? ManagerText.enabled : ManagerText.disabled) { model.enable(ids, enable) }
                ShiftMods(model: model, ids: ids)
                Button(ManagerText.inspect) {
                    model.modsState.selection = ids
                    model.modsState.inspecting = true
                }
                Button(ManagerText.remove, role: .destructive) { model.confirmDelete(ids) }
            }
        }
        .onKeyPress(.space) {
            guard let first = model.selectedMods.first else { return .ignored }
            model.enable(model.modsState.selection, !first.enabled)
            return .handled
        }
        .onChange(of: rows.map(\.id), initial: true) { _, visible in
            model.modsState.selection.formIntersection(visible)
        }
        .overlay {
            if rows.isEmpty { Text(ManagerText.noResults).foregroundStyle(.secondary) }
        }
    }

    private func drop(at target: Int, items: [TableDrop]) {
        var files = [URL](), ids = Set<String>()
        for item in items {
            switch item {
            case .file(let url): files.append(url)
            case .pack(let id): ids.insert(id)
            }
        }
        if files.isEmpty { model.moveMods(ids, to: target) }
        else { model.receive(files) }
    }
}

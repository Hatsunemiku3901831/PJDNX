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
            TableColumn(ManagerText.name, value: \.title) { row in
                if model.modsState.filter.canMove {
                    HStack(spacing: 4) {
                        ReorderHandle { target in
                            let selected = model.modsState.selection
                            model.moveMods(selected.contains(row.id) ? selected : [row.id], to: target)
                        }
                        .frame(width: 18, height: 18)
                        Text(row.title)
                    }
                } else { Text(row.title) }
            }.width(min: 90, ideal: 155)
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
            ForEach(rows) { row in TableRow(row) }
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
            // A disabled table still gets its keys.
            guard !model.busy, let first = model.selectedMods.first else { return .ignored }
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
}

// Keep local reordering separate from Finder drops, which belong to the window.
private struct ReorderHandle: NSViewRepresentable {
    let move: (Int) -> Void

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.isBordered = false
        view.title = ""
        view.imagePosition = .imageOnly
        view.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: ManagerText.reorder)
        view.contentTintColor = .secondaryLabelColor
        return view
    }

    func updateNSView(_ view: Handle, context: Context) { view.move = move }

    final class Handle: NSButton {
        var move: ((Int) -> Void)?
        private let line = NSView()

        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            line.removeFromSuperview()
            guard let table = enclosingScrollView?.documentView as? NSTableView else { return }
            table.autoscroll(with: event)
            guard let index = insertion(in: table, event: event) else { return }
            let y = index == table.numberOfRows ? table.rect(ofRow: index - 1).maxY : table.rect(ofRow: index).minY
            line.frame = NSRect(x: 0, y: y, width: table.bounds.width, height: 2)
            line.wantsLayer = true
            line.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            table.addSubview(line)
        }

        override func mouseUp(with event: NSEvent) {
            defer { line.removeFromSuperview() }
            guard let table = line.superview as? NSTableView,
                  let index = insertion(in: table, event: event) else { return }
            move?(index)
        }

        private func insertion(in table: NSTableView, event: NSEvent) -> Int? {
            let point = table.convert(event.locationInWindow, from: nil)
            guard table.visibleRect.contains(point) else { return nil }
            let row = table.row(at: point)
            if row < 0 { return table.numberOfRows }
            return point.y < table.rect(ofRow: row).midY ? row : row + 1
        }
    }
}

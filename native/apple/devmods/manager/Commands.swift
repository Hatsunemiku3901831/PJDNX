import PJDManage
import PJDModKit
import SwiftUI

struct Licenses: View {
    @State private var paragraphs = [String]()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(verbatim: paragraphs[index])
                }
            }
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .padding()
        }
        .onAppear {
            let file = Bundle.main.url(forResource: "licenses", withExtension: "txt")!
            let text = try! String(contentsOf: file, encoding: .utf8)
            paragraphs = text.components(separatedBy: "\n\n")
        }
    }
}

struct ShiftMods: View {
    @ObservedObject var model: Manager
    let ids: Set<String>
    var shortcuts = false

    var body: some View {
        let rows = model.visibleMods
        let selected = rows.indices.filter { ids.contains(rows[$0].id) }
        let canMove = model.modsState.filter.canMove
        let up = (selected.first ?? 0) - 1
        let down = (selected.last ?? rows.count) + 2
        Button(ManagerText.up) { model.moveMods(ids, to: up) }
            .disabled(!canMove || up < 0)
            .keyboardShortcut(shortcuts ? KeyboardShortcut(.upArrow, modifiers: [.option, .command]) : nil)
        Button(ManagerText.down) { model.moveMods(ids, to: down) }
            .disabled(!canMove || down > rows.count)
            .keyboardShortcut(shortcuts ? KeyboardShortcut(.downArrow, modifiers: [.option, .command]) : nil)
    }
}

struct ProfileMenu: View {
    @ObservedObject var model: Manager

    var body: some View {
        let profiles = model.modsState.profiles
        let current = profiles.name
        Menu(ManagerText.profiles, systemImage: "square.stack") {
            ForEach(profiles.names, id: \.self) { name in
                Toggle(name, isOn: Binding(get: { name == current }, set: { select in
                    if select { model.changeProfile(.select(name), action: ManagerText.switchAction(name)) }
                }))
            }
            Divider()
            Button(ManagerText.create) {
                model.modsState.profileName = ""
                model.modsState.form = .create
            }
            Button(ManagerText.copy) {
                model.modsState.profileName = ManagerText.copyName(current)
                model.modsState.form = .copy
            }
            Button(ManagerText.rename) {
                model.modsState.profileName = current
                model.modsState.form = .rename
            }
            Button(ManagerText.deleteProfile(current)) {
                model.changeProfile(.delete, action: ManagerText.deleteAction(current))
            }
            .disabled(profiles.names.count == 1)
        }
        .disabled(model.mods == nil || model.busy)
    }
}

struct ManagerCommands: Commands {
    @ObservedObject var model: Manager
    @Environment(\.openWindow) private var openWindow

    private var ready: Bool {
        if case .ready = model.state { return true }
        return false
    }

    private var busy: Bool { model.busy }
    private var viewingMods: Bool { model.page == .mods && model.mods != nil }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(ManagerText.update, action: releases)
        }
        CommandGroup(replacing: .newItem) {
            Button(ManagerText.files) { model.pickMods(folder: false) }
                .keyboardShortcut("o")
                .disabled(busy)
            Button(ManagerText.folder) { model.pickMods(folder: true) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(busy)
        }
        CommandGroup(after: .pasteboard) {
            Button(ManagerText.find) { model.modsState.searching = true }
                .keyboardShortcut("f")
                .disabled(!viewingMods)
        }
        CommandGroup(before: .sidebar) {
            Toggle(ManagerText.inspector, isOn: $model.modsState.inspecting)
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!viewingMods)
        }
        CommandMenu(DeviceText.title) {
            let ids = model.modsState.selection
            let rows = model.selectedMods
            Button(ManagerText.enabled) { model.enable(ids, true) }
                .disabled(busy || !viewingMods || !rows.contains { !$0.enabled })
            Button(ManagerText.disabled) { model.enable(ids, false) }
                .disabled(busy || !viewingMods || !rows.contains { $0.enabled })
            ShiftMods(model: model, ids: ids, shortcuts: true).disabled(busy || !viewingMods)
            Button(ManagerText.remove) { model.confirmDelete(ids) }
                .disabled(busy || !viewingMods || rows.isEmpty)
            Button(DeviceText.apply) { model.mods?.apply() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(busy || !model.pendingChanges)
            ProfileMenu(model: model)
        }
        CommandMenu(ManagerText.game) {
            Button(model.playTitle, action: model.play)
                .keyboardShortcut("r")
                .disabled(!model.canPlay)
            Button(ManagerText.direct, action: model.openGame)
                .disabled(!model.hasGame || model.playing || model.showingSheet)
            Button(ManagerText.exitGame, action: model.exitGame).disabled(!model.playing)
            Button(ManagerText.log, action: model.showLog).disabled(!ready)
            Button(ManagerText.reveal, action: model.revealData).disabled(!ready)
        }
        CommandGroup(replacing: .help) {
            Button(ManagerText.manual, action: releases)
            Button(GameText.licenses) { openWindow(id: "licenses") }
        }
    }

    private func releases() { NSWorkspace.shared.open(URL(string: ManagerText.releases)!) }
}

import PJDManage
import PJDModKit
import SwiftUI

struct GameView: View {
    @ObservedObject var model: Manager
    @ObservedObject var game: GameModel
    private typealias Deletion = (title: String, hint: String, button: String, action: () -> Void)
    @State private var deleting: Deletion?

    var body: some View {
        Form {
            Section {
                status
                if game.prepareError != nil { Button(GameText.retry) { game.prepare() } }
            }
            if !game.failed.isEmpty {
                Section(GameText.failed) {
                    ForEach(game.failed, id: \.name) { item in
                        line(game.title(item.name), reason(item.note!)).foregroundStyle(.red)
                    }
                }
            }
            Section(GameText.importSection) {
                HStack {
                    Button(GameText.pickFiles) { game.pick(folder: false) }
                    Button(GameText.pickFolder) { game.pick(folder: true) }
                    Button(GameText.rescan) { game.look() }
                }
                Text(ManagerText.pickHint).foregroundStyle(.secondary)
                if game.receiving { ProgressView(DeviceText.receiving) }
                if game.received > 0 {
                    Text(GameText.received(game.received) +
                         (model.hasGame ? GameText.openMods : GameText.openModsLater))
                }
            }
            if game.scanning {
                Section(GameText.found) { ProgressView(GameText.scanning) }
            } else if game.selected {
                found
            }
            if !game.installed.isEmpty { installed }
            Section(GameText.storage) {
                space(GameText.title, game.used)
                space(GameText.mods, game.mods)
                space(GameText.originals, game.originals,
                      (GameText.deleteOriginals, GameText.deleteOriginalsHint(game.originals), GameText.erase,
                       { game.clean(keys: false) }))
                space(GameText.keys, game.keys,
                      (GameText.deleteKeys, GameText.deleteKeysHint, GameText.delete, { game.clean(keys: true) }))
                space(GameText.available, game.available)
            }
        }
        .formStyle(.grouped)
        .disabled(game.busy)
        .alert(deleting?.title ?? "", isPresented: Binding(get: { deleting != nil },
                                                          set: { if !$0 { deleting = nil } }),
               presenting: deleting) { item in
            Button(item.button, role: .destructive, action: item.action)
            Button(GameText.cancel, role: .cancel) {}
        } message: { item in
            Text(item.hint)
        }
        .alert(DeviceText.cannotDelete, isPresented: Binding(get: { game.deleteError != nil },
                                                            set: { if !$0 { game.deleteError = nil } })) {
            Button(DeviceText.ok, role: .cancel) {}
        } message: {
            Text(game.deleteError ?? "")
        }
        .alert(DeviceText.cannotReceive, isPresented: Binding(get: { game.refused != nil },
                                                             set: { if !$0 { game.refused = nil } })) {
            Button(DeviceText.ok, role: .cancel) {}
        } message: {
            Text(game.refused ?? "")
        }
    }

    @ViewBuilder private var status: some View {
        switch game.status {
        case .preparing:
            line(GameText.preparing, GameText.preparingHint)
        case .deleted:
            if let error = game.prepareError {
                line(GameText.prepareFailed, reason(error))
            } else if let message = game.message {
                line(ManagerText.deleted, message)
            } else {
                Text(ManagerText.deleted).font(.headline)
            }
        case .ready:
            line(model.playing ? ManagerText.gameNext : ManagerText.gameReady,
                 game.message ?? GameText.completed(game.content, missing: game.missing.count))
        case .failed(let error):
            line(GameText.prepareFailed, reason(error))
        case .damaged:
            line(GameText.hasDamage, game.message ?? GameText.damageHint)
        case .empty:
            line(GameText.empty, game.message ?? GameText.emptyHint(version: game.version, package: game.package))
        case .installed:
            line(game.content, game.message ?? GameText.used(game.used))
        }
    }

    private var found: some View {
        let scan = game.scan
        return Section(GameText.found) {
            if let base = game.foundBase {
                line(game.title(base.name), GameText.source(bytes: base.bytes, file: base.source))
            }
            ForEach(game.foundSongs, id: \.name) { row in
                Toggle(isOn: Binding(get: { game.checked.contains(row.name) }, set: { _ in game.toggle(row.name) })) {
                    item(row)
                }
                .toggleStyle(.checkbox)
            }
            if game.unlocks > 0 { line(GameText.unlocks(game.unlocks), GameText.unlocksHint) }
            ForEach(game.wrong, id: \.name) { row in
                line(game.title(row.name), reason(row.note!)).foregroundStyle(.red)
            }
            if !scan.refused.isEmpty {
                Text(GameText.unusable).font(.headline)
                ForEach(scan.refused.indices, id: \.self) { i in
                    let bad = scan.refused[i]
                    line(bad.source, bad.note.what + bad.note.fix).foregroundStyle(.red)
                }
            }
            switch scan.keys {
            case .none: line(GameText.needKeys, ManagerText.needKeysHint)
            case .missing: line(GameText.oldKeys, GameText.missingKeys(scan.missingKeys))
            case .wrong: line(GameText.wrongKeys, GameText.wrongKeysHint)
            case .fine: EmptyView()
            }
            Text(GameText.space(write: game.write, need: game.need, available: game.available)).monospacedDigit()
            if game.canConsume {
                Toggle(isOn: $game.consume) { line(GameText.consume, ManagerText.consumeHint) }
            }
            Button(GameText.start) { game.run() }
                .disabled(!game.canStart(available: game.available))
            Button(GameText.discardSelection) { game.discard() }
        }
    }

    private var installed: some View {
        let missing = game.missing
        return Section {
            if !game.installedDLC.isEmpty && !game.canRemoveDLC { Text(ManagerText.quitFirst) }
            if let base = game.installedBase { item(base) }
            ForEach(game.installedDLC, id: \.name) { row in
                HStack {
                    item(row)
                    Spacer()
                    deleteButton(row)
                }
                .contentShape(Rectangle())
                .contextMenu { deleteButton(row) }
            }
            if !missing.isEmpty {
                DisclosureGroup(GameText.missingDLC(missing.count)) {
                    ForEach(missing, id: \.name) { Text(game.title($0.name)) }
                }
            }
            Button(GameText.verify) { game.verify() }
        } header: {
            Text(GameText.installed)
        } footer: {
            Text(GameText.verifyHint(game.used))
        }
    }

    private func deleteButton(_ row: GameScan.Row) -> some View {
        Button(GameText.delete, role: .destructive) {
            let songs = game.record(row.name)?.songs.count ?? 0
            deleting = (GameText.deleteDLC(game.title(row.name)),
                        GameText.deleteDLCHint(songs: songs, bytes: row.bytes),
                        GameText.delete, { game.remove(row.name) })
        }
        .disabled(!game.canRemoveDLC)
    }

    @ViewBuilder private func item(_ row: GameScan.Row) -> some View {
        let title = game.title(row.name)
        if game.bad(row) {
            line(title, GameText.bad).foregroundStyle(.red)
        } else if row.name == "romfs" {
            line(title, GameText.size(row.bytes))
        } else {
            let info = game.record(row.name)!
            VStack(alignment: .leading, spacing: 4) {
                line(title, GameText.dlc(id: String(info.title.suffix(5)), songs: info.songs.count, bytes: row.bytes))
                if !info.songs.isEmpty {
                    Text(info.songs.joined(separator: ManagerText.songSeparator))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func reason(_ note: GameNote) -> String { note.what + note.fix + note.kept }

    private func line(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func space(_ title: String, _ bytes: Int, _ request: Deletion? = nil) -> some View {
        if bytes > 0 {
            HStack {
                LabeledContent(title, value: GameText.size(bytes)).monospacedDigit()
                if let request {
                    Button(request.button, role: .destructive) { deleting = request }.buttonStyle(.borderless)
                }
            }
        }
    }
}

import PJDModKit
import SwiftUI

struct PJDPage: View {
    let mods: PJDModManager?
    let game: PJDGameManager

    var body: some View {
        NavigationStack {
            if let mods { PJDModView(manager: mods, game: game) }
            else { PJDGameView(game: game) }
        }
    }
}

struct PJDGameView: View {
    @ObservedObject var game: PJDGameManager
    @State private var entered = false
    private typealias Deletion = (title: String, hint: String, button: String, action: () -> Void)
    @State private var deleting: Deletion?
    private var busy: Bool { game.doing != nil || game.receiving || game.scanning }

    var body: some View {
        List {
            Section {
                status
                if game.deleted || game.completed { Button(GameText.quit) { game.quit() } }
                if !game.deleted && game.prepareError != nil { Button(GameText.retry) { game.prepare() } }
            }
            if !game.deleted {
                if !game.failed.isEmpty {
                    Section(GameText.failed) {
                        ForEach(game.failed, id: \.name) { item in
                            line(game.title(item.name), reason(item.note!)).foregroundStyle(.red)
                        }
                    }
                }
                Section {
                    Button(GameText.pickFiles) { game.pick(folder: false) }
                    Button(GameText.pickFolder) { game.pick(folder: true) }
                    Button(GameText.rescan) { game.look() }
                    if game.receiving { ProgressView(DeviceText.receiving) }
                    if game.received > 0 {
                        Text(GameText.received(game.received) +
                             (pjdBoot.state == .ready ? GameText.openMods : GameText.openModsLater))
                    }
                } header: {
                    Text(GameText.importSection)
                } footer: {
                    Text(GameText.pickHint + "\n" + GameText.inboxHint(game.app))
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
                Section {
                    NavigationLink(GameText.licenses) { PJDLicenses() }
                }
            }
        }
        .disabled(busy)
        .navigationTitle(GameText.title)
        .navigationBarBackButtonHidden(busy || game.deleted)
        .toolbar {
            if pjdBoot.state == .ready && !busy && !game.deleted {
                Button(GameText.done) { controller!.rootView.mods!.close() }
            }
        }
        .navigationDestination(isPresented: Binding(get: { game.doing != nil }, set: { _ in })) {
            GameProgressView(game: game)
        }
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
        .onAppear {
            if !entered {
                entered = true
                if pjdBoot.state == .prepare { game.prepare() }
                else if !game.scanning { game.look() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { _ in
            if !game.deleted && !busy && PJDLongTask.current == nil {
                deleting = nil
                game.look(keepFailures: true)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if game.doing == GameText.preparingTitle {
            line(GameText.preparing, GameText.preparingHint)
        } else if game.deleted {
            line(GameText.deleted, GameText.deletedHint)
        } else if game.completed {
            line(GameText.ready, game.message ?? GameText.completed(game.content, missing: game.missing.count))
        } else if let error = game.prepareError {
            line(GameText.prepareFailed, reason(error))
        } else if game.installed.contains(where: game.bad) {
            line(GameText.hasDamage, game.message ?? GameText.damageHint)
        } else if !game.base {
            line(GameText.empty, game.message ?? GameText.emptyHint(version: game.version, package: game.package))
        } else {
            line(game.content, game.message ?? GameText.used(game.used))
        }
    }

    private var found: some View {
        let scan = game.scan
        let rows = scan.rows.filter { $0.state == .found }
        let dlc = rows.filter { $0.name != "romfs" }
        let songs = dlc.filter { !game.record($0.name)!.songs.isEmpty }
        let wrong = scan.rows.filter { row in
            row.state == .wrong && !game.installed.contains { $0.name == row.name && $0.note == row.note }
        }
        return Section(GameText.found) {
            if let base = rows.first(where: { $0.name == "romfs" }) {
                line(game.title(base.name), GameText.source(bytes: base.bytes, file: base.source))
            }
            ForEach(game.sorted(songs), id: \.name) { row in
                let checked = game.checked.contains(row.name)
                Button {
                    if checked { game.checked.remove(row.name) }
                    else { game.checked.insert(row.name) }
                } label: {
                    HStack {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                        item(row).foregroundStyle(.primary)
                        Spacer()
                    }.contentShape(Rectangle())
                }
                .accessibilityAddTraits(checked ? .isSelected : [])
            }
            if dlc.count > songs.count { line(GameText.unlocks(dlc.count - songs.count), GameText.unlocksHint) }
            ForEach(wrong, id: \.name) { row in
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
            case .none: line(GameText.needKeys, GameText.needKeysHint)
            case .missing: line(GameText.oldKeys, GameText.missingKeys(scan.missingKeys))
            case .wrong: line(GameText.wrongKeys, GameText.wrongKeysHint)
            case .fine: EmptyView()
            }
            Text(GameText.space(write: game.write, need: game.need, available: game.available)).monospacedDigit()
            if game.canConsume {
                Toggle(isOn: $game.consume) { line(GameText.consume, GameText.consumeHint) }
            }
            Button(GameText.start) { game.run() }
                .disabled(game.checked.isEmpty || scan.keys != .fine ||
                          !GameText.fits(need: game.need, available: game.available))
            Button(GameText.discardSelection) { game.discard() }
        }
    }

    private var installed: some View {
        let rows = game.installed, missing = game.missing
        return Section {
            if let base = rows.first(where: { $0.name == "romfs" }) { item(base) }
            ForEach(game.sorted(rows.filter { $0.name != "romfs" }), id: \.name) { row in
                item(row).swipeActions(allowsFullSwipe: false) {
                    Button(GameText.delete, role: .destructive) {
                        let songs = game.record(row.name)?.songs.count ?? 0
                        deleting = (GameText.deleteDLC(game.title(row.name)),
                                    GameText.deleteDLCHint(songs: songs, bytes: row.bytes),
                                    GameText.delete, { game.remove(row.name) })
                    }
                }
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
                    Text(info.songs.joined(separator: "、"))
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }

    private func reason(_ note: GameNote) -> String { note.what + note.fix + note.kept }

    private func line(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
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

private struct GameProgressView: View {
    @ObservedObject var game: PJDGameManager

    var body: some View {
        List {
            Section {
                if let phase = game.phase {
                    ProgressView(phase)
                } else if let progress = game.progress {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(progress.title).font(.headline).monospacedDigit()
                        ProgressView(value: progress.value)
                        Text(progress.line).monospacedDigit()
                    }
                }
            } footer: {
                if game.phase == nil {
                    let hint = PJDLongTask.allowed ? DeviceText.leave : DeviceText.stay
                    Text(hint + (game.external ? GameText.external : ""))
                }
            }
        }
        .navigationTitle(game.doing ?? "")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if game.phase == nil { Button(DeviceText.cancel) { game.cancel() } }
        }
    }
}

import PJDManage
import PJDModKit
import SwiftUI

struct ModsState {
    var searching = false
    var filter = ModList()
    var selection = Set<String>()
    var inspecting = true
    var notes = Notes()
    var profiles = Profiles()
    enum Form { case create, copy, rename }
    var form: Form?
    var profileName = ""
    var editing = false
    var deleting: [DevicePack]?
    var notice: (title: String, reason: String)?
}

extension Manager {
    var modBusy: Bool {
        modsState.editing || mods?.receiving == true || mods?.importing == true || mods?.applying == true
    }

    var visibleMods: [DevicePack] { modsState.filter.rows(mods?.page.packs ?? [], search: search) }
    var selectedMods: [DevicePack] { visibleMods.filter { modsState.selection.contains($0.id) } }

    func enable(_ ids: Set<String>, _ enabled: Bool) {
        let packs = mods!.page.packs.filter { ids.contains($0.id) && $0.enabled != enabled }
        let action = ManagerText.toggle(packs, enabled: enabled)
        changeMods(enabled ? DeviceText.cannotEnable : DeviceText.cannotDisable, action: action) { mods, _ in
            try mods.setEnabled(packs.map(\.id), enabled: enabled)
        }
    }

    func moveMods(_ ids: Set<String>, to target: Int) {
        let mods = mods!
        if let move = modsState.filter.move(ids, to: target, visible: visibleMods, resources: mods.page.resources) {
            let original = mods.page.resources.map(\.id)
            var reordered = original
            reordered.move(fromOffsets: move.offsets, toOffset: move.destination)
            guard reordered != original else { return }
            changeMods(ManagerText.cannotReorder, action: ManagerText.reorder) { mods, _ in
                try mods.setOrder(reordered)
            }
        }
    }

    func changeProfile(_ change: Profiles.Change, action: String) {
        changeMods(ManagerText.cannotChange, action: action, profile: true) { mods, _ in
            try mods.changeProfile(change)
        }
    }

    func restore(_ snapshot: Edits.Snapshot) {
        modsState.editing = true
        modQueue.async { [self, mods = mods!] in
            do {
                try snapshot.write()
                let page = try mods.management(), notes = try Notes(home: home)
                let profiles = try Profiles(home: home)
                DispatchQueue.main.async {
                    self.modsState.notes = notes
                    self.modsState.profiles = profiles
                    mods.page = page
                    self.modsState.editing = false
                }
            } catch {
                DispatchQueue.main.async { self.state = .failed(DeviceText.reason(error)) }
            }
        }
    }

    func confirmDelete(_ ids: Set<String>) {
        modsState.deleting = mods!.page.packs.filter { ids.contains($0.id) }
    }

    func deleteMods(_ ids: [String]) {
        changeMods(DeviceText.cannotDelete) { mods, notes in try mods.delete(ids, notes: &notes) }
    }

    private func changeMods(_ title: String, action: String? = nil, profile: Bool = false,
                            change: @escaping (ModModel, inout Notes) throws -> Void) {
        modsState.editing = true
        modQueue.async { [self, mods = mods!, notes = modsState.notes] in
            var updated = notes
            do {
                let before = try action.map { _ in try Edits.Snapshot(home: home, profile: profile) }
                let result = Result { try change(mods, &updated) }
                let after = try action.map { _ in try Edits.Snapshot(home: home, profile: profile) }
                let page = try mods.management()
                let saved = try profile ? Profiles(home: home) : nil
                DispatchQueue.main.async { [updated] in
                    if let saved { self.modsState.profiles = saved }
                    if let action, let before, let after {
                        self.edits.record(action, before: before, after: after)
                    } else {
                        self.edits.clear()
                    }
                    self.modsState.notes = updated
                    self.modsState.editing = false
                    mods.page = page
                    if case .failure(let error) = result { self.modsState.notice = (title, DeviceText.reason(error)) }
                }
            } catch {
                DispatchQueue.main.async { self.state = .failed(DeviceText.reason(error)) }
            }
        }
    }

    func note(_ id: String, text: String) {
        modsState.notes[id] = text
        modQueue.async { [self, notes = modsState.notes] in
            do { try notes.save(home: home) }
            catch { DispatchQueue.main.async { self.state = .failed(DeviceText.reason(error)) } }
        }
    }
}

struct ModView: View {
    @ObservedObject var model: Manager
    @ObservedObject var mods: ModModel
    @AppStorage("PJDSkipMovies") private var skipMovies = false

    var body: some View {
        VStack(spacing: 0) {
            if let error = mods.page.bootError { Text(error).foregroundStyle(.red) }
            if mods.receiving { ProgressView(DeviceText.receiving) }
            if !mods.pending.isEmpty { pending }
            if !mods.page.packs.isEmpty {
                filters
                ModTable(model: model)
            } else if mods.pending.isEmpty {
                Text(ManagerText.empty).foregroundStyle(.secondary).padding()
            }
        }
        .inspector(isPresented: $model.modsState.inspecting) {
            ModInspector(model: model).inspectorColumnWidth(min: 200, ideal: 260, max: 420)
        }
        .disabled(model.modBusy)
        .alert(ManagerText.confirm(model.modsState.deleting),
               isPresented: Binding(get: { model.modsState.deleting != nil },
                                    set: { if !$0 { model.modsState.deleting = nil } }),
               presenting: model.modsState.deleting) { item in
            Button(DeviceText.delete, role: .destructive) { model.deleteMods(item.map(\.id)) }
            Button(DeviceText.cancel, role: .cancel) {}
        } message: { item in
            let songs = item.flatMap(\.passedSongs)
            if !songs.isEmpty { Text(ManagerText.consequences(songs)) }
        }
    }

    private var filters: some View {
        HStack {
            Picker(ManagerText.category, selection: $model.modsState.filter.kind) {
                Text(ManagerText.all).tag(nil as PackKind?)
                Text(DeviceText.songs).tag(PackKind.songs)
                Text(DeviceText.costumes).tag(PackKind.costumes)
                Text(DeviceText.resources).tag(PackKind.resources)
            }
            .onChange(of: model.modsState.filter.kind) { _, kind in
                if kind == .resources { model.modsState.filter.order = [] }
            }
            Picker(ManagerText.status, selection: $model.modsState.filter.status) {
                Text(ManagerText.all).tag(ModList.Status.all)
                Text(ManagerText.enabled).tag(ModList.Status.enabled)
                Text(ManagerText.disabled).tag(ModList.Status.disabled)
                Text(ManagerText.problems).tag(ModList.Status.problems)
            }
            Spacer()
            Button(DeviceText.delete, role: .destructive) { model.confirmDelete(model.modsState.selection) }
                .disabled(model.modsState.selection.isEmpty)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
    }

    private var pending: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(DeviceText.pending).font(.headline)
                Spacer()
                Toggle(DeviceText.skipMovies, isOn: $skipMovies)
                Button(DeviceText.importAll) { mods.importAll(movies: !skipMovies) }
            }
            ScrollView {
                ForEach(mods.pending, id: \.url) { item in
                    let line = DeviceText.pendingRow(item)
                    HStack {
                        Text(line.title)
                        Text(line.subtitle).foregroundStyle(.secondary)
                        Spacer()
                        if item.inbox {
                            Button(DeviceText.discard) { mods.discard(item) }
                                .accessibilityLabel(DeviceText.discard + item.name)
                        }
                    }
                }
            }
            .frame(maxHeight: 110)
        }
        .padding()
    }
}

struct ModResults: View {
    @ObservedObject var mods: ModModel
    let waiting: Bool

    var body: some View {
        VStack(alignment: .leading) {
            Text(DeviceText.results).font(.headline)
            if waiting { Text(ManagerText.waiting) }
            List(mods.results.indices, id: \.self) { index in
                let row = mods.results[index]
                if row.details.isEmpty { Text(row.title) }
                else {
                    DisclosureGroup(row.title) {
                        ForEach(row.details.indices, id: \.self) { Text(row.details[$0]) }
                    }
                }
            }
            Button(DeviceText.ok) { mods.showingImport = false }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding()
        .frame(width: 440, height: 300)
        .interactiveDismissDisabled()
    }
}

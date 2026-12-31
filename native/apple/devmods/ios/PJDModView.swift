import PJDModKit
import PJDManage
import SwiftUI

struct PJDModView: View {
    @ObservedObject var manager: PJDModManager
    @ObservedObject var game: PJDGameManager
    @Environment(\.verticalSizeClass) private var height
    @State private var deleting: DevicePack?
    @State private var sorting = false
    @AppStorage(pjdGameHz) private var gameHz = 120
    @AppStorage(pjdStageHz) private var stageHz = 120
    @AppStorage("PJDSkipMovies") private var skipMovies = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    PJDGameView(game: game)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(GameText.title).font(.headline)
                        Text(game.content).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    PJDRatesView(manager: game)
                } label: {
                    ModLine(line: DeviceText.rateRow(gameHz, min(gameHz, stageHz)))
                }
            }
            if manager.receiving { ProgressView(DeviceText.receiving) }
            if let error = manager.page.bootError {
                Text(error).foregroundStyle(.red)
            }
            if !manager.pending.isEmpty {
                Section(DeviceText.pending) {
                    ForEach(manager.pending, id: \.url) { item in
                        ModLine(line: DeviceText.pendingRow(item))
                            .swipeActions {
                                if item.inbox {
                                    Button(DeviceText.discard, role: .destructive) { manager.discard(item) }
                                }
                            }
                    }
                    Button(DeviceText.importAll) { manager.importAll(movies: !skipMovies) }
                }
            }
            if !manager.page.packs.isEmpty {
                ForEach(manager.page.sections, id: \.title) { section in
                    Section {
                        ForEach(section.packs, id: \.id) { pack in
                            HStack {
                                NavigationLink {
                                    PackDetails(pack: pack)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(pack.title).font(.headline)
                                        Text(pack.subtitle).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                Toggle(pack.title, isOn: Binding(get: { pack.enabled },
                                                                 set: { manager.toggle(pack, enabled: $0) }))
                                    .labelsHidden()
                            }
                            .swipeActions(allowsFullSwipe: false) {
                                Button(DeviceText.delete, role: .destructive) { deleting = pack }
                            }
                        }
                    } header: {
                        HStack {
                            Text(section.title)
                            if section.sortable {
                                Spacer()
                                Button(DeviceText.sort) { sorting = true }
                            }
                        }
                    } footer: {
                        if section.sortable { Text(DeviceText.priority) }
                    }
                }
            } else if manager.pending.isEmpty {
                Text(DeviceText.empty)
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if height != .compact {
                VStack(spacing: 8) {
                    Button(DeviceText.apply) { manager.apply() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!manager.page.canApply)
                    if !manager.page.canApply {
                        Text(DeviceText.unchanged).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
        }
        .navigationTitle(DeviceText.title)
        .toolbar {
            ToolbarItemGroup(placement: .confirmationAction) {
                Menu(DeviceText.receive) {
                    Button(DeviceText.pickFiles) { manager.pick(folder: false, game: game) }
                    Button(DeviceText.pickFolder) { manager.pick(folder: true, game: game) }
                    Toggle(DeviceText.skipMovies, isOn: $skipMovies)
                }
                .disabled(manager.receiving || manager.importing || manager.applying)
                if height == .compact {
                    Button(DeviceText.apply) { manager.apply() }
                        .disabled(!manager.page.canApply)
                }
                Button(DeviceText.done) { manager.close() }
                    .disabled(manager.importing || manager.applying)
            }
        }
        .disabled(manager.receiving || manager.applying || manager.importing)
        .overlay {
            if manager.applying {
                VStack {
                    ProgressView("正在生成…", value: manager.applyProgress?.value)
                    if let progress = manager.applyProgress { Text(progress.line).monospacedDigit() }
                }
                .padding(30)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .navigationDestination(isPresented: $manager.showingGame) {
            PJDGameView(game: game)
        }
        .navigationDestination(isPresented: $manager.showingImport) {
            ImportView(manager: manager)
        }
        .navigationDestination(isPresented: $sorting) {
            SortView(manager: manager)
        }
        .alert(deleting?.confirm ?? "", isPresented: Binding(get: { deleting != nil },
                                                             set: { if !$0 { deleting = nil } }), presenting: deleting) { pack in
            Button(DeviceText.delete, role: .destructive) { manager.delete(pack) }
            Button(DeviceText.cancel, role: .cancel) {}
        } message: { pack in
            if !pack.songs.isEmpty { Text(DeviceText.keepScores) }
        }
        .alert("已应用", isPresented: $manager.applied) {
            Button("退出游戏") { manager.quit() }
            Button("稍后", role: .cancel) {}
        } message: {
            Text("重启游戏后生效。")
        }
        .alert("应用失败", isPresented: Binding(get: { manager.applyError != nil },
                                             set: { if !$0 { manager.applyError = nil } }), presenting: manager.applyError) { _ in
            Button("好", role: .cancel) {}
        } message: { reason in
            Text("\(reason)\n没有任何改动。")
        }
        .alert(manager.refused?.title ?? "", isPresented: Binding(get: { manager.refused != nil },
                                                                 set: { if !$0 { manager.refused = nil } }),
               presenting: manager.refused) { _ in
            Button(DeviceText.ok, role: .cancel) {}
        } message: { refusal in
            Text(refusal.reason)
        }
    }
}

private struct ModLine: View {
    let line: DeviceLine

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line.title).font(.headline)
            if !line.subtitle.isEmpty {
                Text(line.subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PackDetails: View {
    let pack: DevicePack

    var body: some View {
        List {
            Section {
                ForEach(pack.info, id: \.self) { Text($0) }
            }
            if !pack.songs.isEmpty {
                Section(pack.heading) {
                    ForEach(pack.songs.indices, id: \.self) { ModLine(line: pack.songs[$0]) }
                }
            }
            ForEach(pack.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.lines.indices, id: \.self) { ModLine(line: group.lines[$0]) }
                }
            }
        }
        .navigationTitle(pack.title)
    }
}

private struct SortView: View {
    @ObservedObject var manager: PJDModManager

    var body: some View {
        List {
            Section {
                ForEach(manager.page.resources, id: \.id) { Text($0.title) }
                    .onMove(perform: manager.move)
            } footer: {
                Text(DeviceText.priority)
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(DeviceText.sort)
    }
}

private struct ImportView: View {
    @ObservedObject var manager: PJDModManager

    var body: some View {
        List {
            if manager.importing {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(manager.source).font(.headline)
                        if let step = manager.step {
                            Text(step.title).monospacedDigit()
                            Text(step.subtitle).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                } footer: {
                    Text(PJDLongTask.allowed ? DeviceText.leave : DeviceText.stay)
                }
            } else {
                ForEach(manager.results.indices, id: \.self) { index in
                    let row = manager.results[index]
                    if row.details.isEmpty {
                        Text(row.title)
                    } else {
                        DisclosureGroup(row.title) {
                            ForEach(row.details.indices, id: \.self) { Text(row.details[$0]) }
                        }
                    }
                }
            }
        }
        .navigationTitle(manager.importing ? DeviceText.importing : DeviceText.results)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if manager.importing {
                    Button(DeviceText.cancel) { manager.cancel() }
                } else {
                    Button(DeviceText.done) { manager.showingImport = false }
                }
            }
        }
    }
}

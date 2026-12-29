import PJDModKit
import SwiftUI

struct ManagerScene: Scene {
    @ObservedObject var model: Manager

    var body: some Scene {
        Window("", id: "main") {
            ManagerWindow(model: model)
                .frame(minWidth: 760, minHeight: 420)
                // Opening a file from outside replaces this window, so quitting is left to the last window closing.
                .onDisappear {
                    for window in NSApp.windows where window.canBecomeMain && window.identifier?.rawValue != "main" {
                        window.close()
                    }
                }
                .dismissalConfirmationDialog(ManagerText.unfinished, shouldPresent: model.progress != nil) {
                    Button(ManagerText.resume, role: .cancel) {}
                    Button(ManagerText.quit, role: .destructive) {
                        model.quitConfirmed = true
                        model.quit()
                    }
                }
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            SidebarCommands()
            ManagerCommands(model: model)
        }
        Window(GameText.licenses, id: "licenses") { Licenses() }
            .defaultSize(width: 620, height: 520)
            .commandsRemoved()
        Settings { GeneralSettings(model: model) }
    }
}

extension Manager {
    var showingSheet: Bool { progress != nil || mods?.showingImport == true || modsState.form != nil }
    var busy: Bool {
        guard case .ready = state else { return true }
        return modBusy || game?.busy == true || showingSheet
    }
    var viewingMods: Bool { page == .mods && mods != nil }
    var canPlay: Bool { playing || (!showingSheet && (hasGame || needsPreparation)) }
}

private struct ManagerWindow: View {
    @Environment(\.undoManager) private var undoManager
    @ObservedObject var model: Manager

    var body: some View {
        switch model.state {
        case .opening: ProgressView()
        case .failed(let message): Text(message)
        case .missing(let path):
            VStack {
                Text(ManagerText.missing(path))
                if let message = model.dataBlocked { Text(message) }
                HStack {
                    Button(ManagerText.retry, action: model.start)
                    Group {
                        Button(ManagerText.useData) { model.pickData(existing: true) }
                        Button(ManagerText.fresh) { model.relocate(.fresh) }
                    }
                    .disabled(model.dataBlocked != nil)
                }
                .disabled(model.moving != nil)
            }
        case .ready:
            NavigationSplitView {
                List(selection: $model.page) {
                    Label(DeviceText.title, systemImage: "music.note.list").tag(Manager.Page.mods)
                    Label(GameText.title, systemImage: "opticaldisc").tag(Manager.Page.game)
                }
                .navigationSplitViewColumnWidth(180)
            } detail: {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        if model.interrupted {
                            HStack {
                                Text(ManagerText.interrupted)
                                Button(ManagerText.log, action: model.showLog)
                            }.padding(.vertical, 6)
                        }
                        if model.page == .mods {
                            if let mods = model.mods { ModView(model: model, mods: mods) }
                            else if !model.hasGame { Text(ManagerText.needGame) }
                        }
                        else if model.page == .game, let game = model.game { GameView(model: model, game: game) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    HStack {
                        ProfileMenu(model: model).labelStyle(.titleOnly).fixedSize()
                        Spacer()
                        Button(DeviceText.receive) { model.pickMods(folder: false) }
                            .disabled(model.modBusy || model.game?.busy == true)
                        Button(DeviceText.apply) { model.mods?.apply() }
                            .disabled(!model.pendingChanges || model.modBusy || model.game?.busy == true)
                        Button(model.playTitle, action: model.play)
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canPlay)
                    }
                    .padding(10)
                }
            }
            .onChange(of: undoManager, initial: true) { _, manager in model.edits.manager = manager }
            .modifier(FileDrop(model: model))
            .navigationTitle(model.modsState.profiles.name)
            .navigationSubtitle(ManagerText.summary(model.mods?.page))
            .toolbar {
                ToolbarItem { SearchBox(model: model).frame(width: 180).disabled(!model.viewingMods) }
            }
            .alert(model.modsState.notice?.title ?? "",
                   isPresented: Binding(get: { model.modsState.notice != nil },
                                        set: { if !$0 { model.modsState.notice = nil } }),
                   presenting: model.modsState.notice) { _ in
                Button(DeviceText.ok, role: .cancel) {}
            } message: { notice in
                if !notice.reason.isEmpty { Text(notice.reason) }
            }
            .disabled(model.progress != nil)
            .overlay {
                if model.progress != nil { Color.black.opacity(0.15).ignoresSafeArea() }
                if let progress = model.progress {
                    let importing = model.mods?.importing == true
                    VStack(alignment: .leading, spacing: 12) {
                        Text(importing ? model.mods!.source : progress.title).font(.headline)
                        if let moving = model.moving { MoveProgress(progress: moving) }
                        else { ProgressView(value: progress.value).accessibilityLabel(progress.title) }
                        Text(progress.line).foregroundStyle(.secondary)
                        if importing { Text(ManagerText.leave) }
                        if model.game?.scanning == true { Text(ManagerText.waiting) }
                        if model.game?.phase == nil {
                            if let game = model.game, game.doing != nil {
                                Text(ManagerText.leave + (game.external ? GameText.external : ""))
                            }
                            Button(DeviceText.cancel, role: .cancel) { progress.flag.cancel() }
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding(20)
                    .frame(width: 380)
                    .modifier(FileDrop(model: model))
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .sheet(isPresented: .constant(model.progress == nil && model.showingSheet)) {
                if let form = model.modsState.form {
                    ProfileForm(model: model, form: form)
                } else if let mods = model.mods {
                    ModResults(mods: mods, waiting: model.game?.scanning == true)
                        .modifier(FileDrop(model: model))
                }
            }
        }
    }
}

// Takes files dropped anywhere on the view and outlines it while they hover.
private struct FileDrop: ViewModifier {
    let model: Manager
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { files, _ in model.receive(files) }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: hovering = true
                default: hovering = false
                }
            }
            .overlay { if hovering { Rectangle().strokeBorder(.tint, lineWidth: 4).allowsHitTesting(false) } }
    }
}

struct MoveProgress: View {
    let progress: Progress

    var body: some View {
        // Observing Progress directly can deadlock SwiftUI with the copy thread.
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let total = Int(progress.totalUnitCount)
            let done = Int(progress.completedUnitCount)
            ProgressView(value: total > 0 ? Double(done) / Double(total) : nil) {
                Text("\(GameText.size(done)) / \(GameText.size(total))")
            }
        }
    }
}

private struct ProfileForm: View {
    @ObservedObject var model: Manager
    let form: ModsState.Form

    var body: some View {
        let profiles = model.modsState.profiles
        let current = profiles.name
        let name = model.modsState.profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = profiles.names.contains(name) && !(form == .rename && name == current)
        VStack(alignment: .leading, spacing: 12) {
            Group {
                switch form {
                case .create: Text(ManagerText.createTitle)
                case .copy: Text(ManagerText.copyTitle(current))
                case .rename: Text(ManagerText.renameTitle(current))
                }
            }.font(.headline)
            TextField(ManagerText.name, text: $model.modsState.profileName)
            if duplicate { Text(ManagerText.duplicate(name)).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(DeviceText.cancel) { model.modsState.form = nil }.keyboardShortcut(.cancelAction)
                Button(DeviceText.ok) {
                    model.modsState.form = nil
                    switch form {
                    case .create: model.changeProfile(.create(name), action: ManagerText.createAction(name))
                    case .copy: model.changeProfile(.copy(name), action: ManagerText.copyAction(current))
                    case .rename: model.changeProfile(.rename(name), action: ManagerText.renameAction)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || duplicate)
            }
        }
        .padding(20)
        .frame(width: 360)
        .interactiveDismissDisabled()
    }
}

private struct SearchBox: NSViewRepresentable {
    @ObservedObject var model: Manager

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = ManagerText.search
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if model.modsState.searching {
            field.selectText(nil)
            DispatchQueue.main.async { model.modsState.searching = false }
        }
        if field.stringValue != model.search { field.stringValue = model.search }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let model: Manager
        init(_ model: Manager) { self.model = model }
        func controlTextDidChange(_ notification: Notification) {
            model.search = (notification.object as! NSSearchField).stringValue
        }
    }
}

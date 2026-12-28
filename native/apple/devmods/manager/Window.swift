import PJDModKit
import SwiftUI

struct ManagerScene: Scene {
    @ObservedObject var model: Manager

    var body: some Scene {
        Window("", id: "main") {
            ManagerWindow(model: model)
                .frame(minWidth: 760, minHeight: 420)
                .onDisappear { model.quit() }
        }
        .defaultSize(width: 1100, height: 700)
        .commands { SidebarCommands() }
        Settings { GeneralSettings(model: model) }
    }
}

private struct ManagerWindow: View {
    @ObservedObject var model: Manager

    var body: some View {
        switch model.state {
        case .opening: ProgressView()
        case .failed(let message): Text(message)
        case .missing(let path):
            VStack {
                Text(ManagerText.missing(path))
                Button(ManagerText.retry, action: model.start)
            }
        case .ready:
            NavigationSplitView {
                List(selection: $model.page) {
                    Label(DeviceText.title, systemImage: "music.note.list").tag(Manager.Page.mods)
                    Label(GameText.title, systemImage: "opticaldisc").tag(Manager.Page.game)
                }
                .navigationSplitViewColumnWidth(180)
            } detail: {
                if model.page == .mods && !model.hasGame { Text(ManagerText.needGame) }
                else { Color.clear }
            }
            .safeAreaInset(edge: .top) {
                if model.interrupted {
                    HStack {
                        Text(ManagerText.interrupted)
                        Button(ManagerText.log, action: model.showLog)
                    }
                }
            }
            .navigationTitle(ManagerText.title)
            .navigationSubtitle(ManagerText.summary(model.mods?.page))
            .toolbar {
                ToolbarItem { SearchBox(model: model).frame(width: 240) }
                ToolbarItemGroup(placement: .automatic) {
                    Button(DeviceText.receive, systemImage: "square.and.arrow.down") {}.disabled(true)
                    Button(DeviceText.apply, systemImage: "checkmark.circle") {}.disabled(true)
                    Button(model.playTitle, systemImage: "play.fill", action: model.play)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.playing && !model.hasGame)
                }
            }
            .sheet(isPresented: .constant(model.progress != nil)) {
                if let progress = model.progress {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(progress.title).font(.headline)
                        ProgressView(value: progress.value).accessibilityLabel(progress.title)
                        Text(progress.line).foregroundStyle(.secondary)
                        Button(DeviceText.cancel, role: .cancel) { progress.flag.cancel() }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(20)
                    .frame(width: 380)
                    .interactiveDismissDisabled()
                }
            }
        }
    }
}

// SwiftUI's searchable always places the field after the play button on macOS.
private struct SearchBox: NSViewRepresentable {
    let model: Manager

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = ManagerText.search
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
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

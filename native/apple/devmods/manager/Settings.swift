import PJDManage
import PJDModKit
import SwiftUI

struct GeneralSettings: View {
    @ObservedObject var model: Manager
    @State private var choosing = false
    private enum Page { case general, keys, data }
    @State private var page = Page.general

    var body: some View {
        TabView(selection: $page) {
            Tab(ManagerText.general, systemImage: "gearshape", value: Page.general) {
                if case .ready = model.state {
                    Form {
                        Toggle(ManagerText.fullscreen, isOn: $model.preferences.fullscreen)
                        LabeledContent(ManagerText.screenshots) {
                            Text((model.preferences.screenshots as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle)
                            Button(ManagerText.choose) { choosing = true }
                        }
                        Toggle(isOn: $model.preferences.display120) {
                            Text(ManagerText.display120)
                            Text(ManagerText.switchNote)
                        }
                        Toggle(isOn: $model.preferences.metalfx) {
                            Text(ManagerText.metalfx)
                            Text(ManagerText.keyNote)
                        }
                        Section {
                            Picker(DeviceText.gameRate, selection: $model.preferences.gameHz) {
                                Text("120").tag(120)
                                Text("60").tag(60)
                            }
                            Picker(DeviceText.stageRate, selection: Binding(
                                get: { min(model.preferences.gameHz, model.preferences.stageHz) },
                                set: { model.preferences.stageHz = $0 }
                            )) {
                                Text("120").tag(120)
                                Text("60").tag(60)
                            }
                            .disabled(model.preferences.gameHz == 60)
                        } footer: {
                            Text(DeviceText.rateNote)
                        }
                        Section {
                            Toggle(ManagerText.overlay, isOn: $model.preferences.overlay)
                            LabeledContent(ManagerText.overlayItems) {
                                ForEach(OverlayItem.allCases, id: \.self) { item in
                                    Toggle(ManagerText.title(item), isOn: Binding(
                                        get: { model.preferences.overlayItems.contains(item) },
                                        set: { _ in model.preferences.overlayItems.formSymmetricDifference([item]) }
                                    ))
                                    .toggleStyle(.checkbox)
                                }
                            }
                            .disabled(!model.preferences.overlay)
                        } footer: {
                            Text(ManagerText.overlayNote)
                        }
                    }
                    .formStyle(.grouped)
                    .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                        switch result {
                        case .success(let folder): model.preferences.screenshots = folder.path
                        case .failure(let error): model.state = .failed(error.localizedDescription)
                        }
                    }
                }
            }
            Tab(ManagerText.keys, systemImage: "keyboard", value: Page.keys) {
                if case .ready = model.state { KeysView(model: model) }
            }
            Tab(ManagerText.data, systemImage: "externaldrive", value: Page.data) {
                if case .ready = model.state { DataSettings(model: model) }
            }
        }
        .onChange(of: model.preferences) { model.save() }
        .frame(width: 520, height: page == .general ? 520 : page == .keys ? 480 : 280)
    }
}

private struct DataSettings: View {
    @ObservedObject var model: Manager

    var body: some View {
        Form {
            Section {
                Text(model.dataPath).textSelection(.enabled)
                HStack {
                    if let bytes = model.dataSize { Text(GameText.used(bytes)) }
                    Spacer()
                    Button(ManagerText.showData, action: model.revealData)
                }
            }
            if let progress = model.moving {
                HStack {
                    MoveProgress(progress: progress)
                    Button(DeviceText.cancel) { progress.cancel() }
                }
            } else {
                HStack {
                    Button(ManagerText.moveData) { model.pickData(existing: false) }
                    Button(ManagerText.defaultData) { model.relocate(.home) }
                    Button(ManagerText.useData) { model.pickData(existing: true) }
                }
                .disabled(model.busy || model.dataBlocked != nil)
                if let message = model.dataBlocked { Text(message).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.measureData)
        .onChange(of: model.dataPath) { model.measureData() }
    }
}

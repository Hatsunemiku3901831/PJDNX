import SwiftUI

struct GeneralSettings: View {
    @ObservedObject var model: Manager
    @State private var choosing = false
    @State private var keys = false

    var body: some View {
        TabView(selection: $keys) {
            Tab(ManagerText.general, systemImage: "gearshape", value: false) {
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
            Tab(ManagerText.keys, systemImage: "keyboard", value: true) {
                if case .ready = model.state { KeysView(model: model) }
            }
        }
        .onChange(of: model.preferences) { model.save() }
        .frame(width: 520, height: keys ? 480 : 280)
    }
}

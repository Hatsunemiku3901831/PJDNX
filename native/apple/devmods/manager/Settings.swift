import SwiftUI

struct GeneralSettings: View {
    @ObservedObject var model: Manager
    @State private var choosing = false

    var body: some View {
        TabView {
            Tab(ManagerText.general, systemImage: "gearshape") {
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
                    .onChange(of: model.preferences) { model.save() }
                }
            }
        }
        .frame(width: 520, height: 280)
    }
}

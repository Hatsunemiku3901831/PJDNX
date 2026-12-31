import PJDModKit
import SwiftUI

struct PJDRatesView: View {
    let manager: PJDGameManager
    @AppStorage(pjdGameHz) private var gameHz = 120
    @AppStorage(pjdStageHz) private var stageHz = 120
    @State private var changed = false

    var body: some View {
        List {
            Section {
                LabeledContent(DeviceText.gameRate) {
                    Picker(DeviceText.gameRate, selection: $gameHz) {
                        Text("120").tag(120)
                        Text("60").tag(60)
                    }
                }
                LabeledContent(DeviceText.stageRate) {
                    Picker(DeviceText.stageRate, selection: Binding(get: { min(gameHz, stageHz) },
                                                                   set: { stageHz = $0 })) {
                        Text("120").tag(120)
                        Text("60").tag(60)
                    }
                }
                .disabled(gameHz == 60)
                if changed { Button(GameText.quit) { manager.quit() } }
            } footer: {
                Text(DeviceText.rateNote)
            }
            .pickerStyle(.segmented)
        }
        .navigationTitle(DeviceText.rates)
        .onChange(of: gameHz) { changed = true }
        .onChange(of: stageHz) { changed = true }
    }
}

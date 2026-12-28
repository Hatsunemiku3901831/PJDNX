import PJDManage
import PJDModKit
import SwiftUI

struct ModInspector: View {
    @ObservedObject var model: Manager
    @FocusState private var editing: Bool

    var body: some View {
        let selected = model.selectedMods
        if selected.count > 1 {
            Text(ManagerText.selected(selected.count))
        } else if let pack = selected.first {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(pack.title).font(.title2)
                    ForEach(pack.info.indices, id: \.self) { Text(pack.info[$0]) }
                    if !pack.songs.isEmpty { details(pack.heading, pack.songs) }
                    ForEach(pack.groups, id: \.title) { group in
                        details(group.title, group.lines)
                    }
                    Divider()
                    Text(ManagerText.note).font(.headline)
                    TextField(ManagerText.note, text: Binding(get: { model.modsState.notes[pack.id] },
                                                              set: { model.note(pack.id, text: $0) }), axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityLabel(ManagerText.note)
                        .focused($editing)
                        .onChange(of: editing) { _, focused in model.editingNote(pack, focused: focused) }
                        .onDisappear { model.editingNote(pack, focused: false) }
                        .id(pack.id)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        } else { Text(ManagerText.pickMod).foregroundStyle(.secondary) }
    }

    @ViewBuilder private func details(_ title: String, _ lines: [DeviceLine]) -> some View {
        Divider()
        Text(title).font(.headline)
        ForEach(lines.indices, id: \.self) { index in
            let line = lines[index]
            VStack(alignment: .leading, spacing: 3) {
                Text(line.title)
                if !line.subtitle.isEmpty { Text(line.subtitle).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}

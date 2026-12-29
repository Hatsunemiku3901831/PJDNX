import GameController
import PJDManage
import PJDModKit
import SwiftUI

struct PJDKeysView: View {
    let close: () -> Void
    private static let preference = "EDAN.Keys.v1"
    @State private var map = KeyMap(UserDefaults.standard.dictionary(forKey: preference) as! KeyMap.Bindings?,
                                    defaults: Keys.defaults)
    @State private var history: [KeyMap] = []
    @State private var connected = pjd_keyboard_connected()
    @State private var recording: String?
    @State private var conflict: Conflict?

    private struct Conflict: Identifiable {
        let id: String
        let from: String
        let to: String
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List(Keys.functions, id: \.self) { function in
                    row(function, map.bindings[function] ?? [])
                }
                .scrollDisabled(recording != nil)
                Text(!connected ? DeviceText.connectKeyboard :
                     recording == nil ? DeviceText.keyNote : DeviceText.commandNote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .navigationTitle(DeviceText.keyboard)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button(DeviceText.undo) { apply(history.removeLast()) }
                        .disabled(history.isEmpty || recording != nil)
                    Button(DeviceText.resetKeys) { edit { $0.reset() } }
                        .disabled(map.custom == nil || recording != nil)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(DeviceText.done, action: close).disabled(recording != nil)
                }
            }
        }
        .disabled(recording != nil)
        .overlay {
            if recording != nil {
                Color.clear.ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: stop)
            }
        }
        .alert(item: $conflict) { item in
            Alert(title: Text(DeviceText.moveKey(Keys.labels[item.id]!, Keys.labels[item.from]!,
                                                 Keys.labels[item.to]!)),
                  primaryButton: .cancel(Text(DeviceText.cancel)),
                  secondaryButton: .default(Text(DeviceText.move)) { edit { $0.assign(item.id, to: item.to) } })
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in connected = true }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            stop()
            connected = false
        }
    }

    private func row(_ function: String, _ keys: [String]) -> some View {
        HStack {
            let title = Keys.labels[function]!
            Text(title).frame(width: 96, alignment: .leading)
            if keys.isEmpty {
                Text(DeviceText.noKeys).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(keys, id: \.self) { key in
                            let name = Keys.labels[key]!
                            HStack(spacing: 0) {
                                Text(name)
                                Button {
                                    edit { $0.assign(key, to: nil) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel(DeviceText.dropKey(name))
                            }
                        }
                    }
                }
            }
            if recording == function {
                Text(DeviceText.recording).foregroundStyle(.tint)
            } else {
                Button(DeviceText.addKey) { record(function) }
                    .accessibilityLabel(DeviceText.addKeyTo(title))
                    .disabled(!connected)
            }
        }
        .buttonStyle(.borderless)
        .frame(minHeight: 44)
    }

    private func record(_ function: String) {
        recording = function
        pjd_record_key { name in
            let key = name!
            stop()
            if let owner = map.owner(of: key) {
                if owner != function { conflict = Conflict(id: key, from: owner, to: function) }
            } else {
                edit { $0.assign(key, to: function) }
            }
        }
    }

    private func stop() {
        pjd_record_key(nil)
        recording = nil
    }

    private func edit(_ change: (inout KeyMap) -> Void) {
        var next = map
        change(&next)
        history.append(map)
        apply(next)
    }

    private func apply(_ next: KeyMap) {
        map = next
        UserDefaults.standard.set(next.custom, forKey: Self.preference)
        pjd_keys_reload()
    }
}

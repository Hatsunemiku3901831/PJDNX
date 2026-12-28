import PJDManage
import PJDModKit
import SwiftUI

struct KeysView: View {
    @ObservedObject var model: Manager
    @Environment(\.undoManager) private var undo
    @Environment(\.appearsActive) private var active
    @State private var recording: String?
    @State private var monitor: Any?
    @State private var conflict: Conflict?

    private struct Conflict: Identifiable {
        let id: String
        let from: String
        let to: String
    }

    private var map: KeyMap { KeyMap(model.preferences.keys, defaults: Keys.defaults) }

    var body: some View {
        let bindings = map.bindings
        VStack {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Keys.functions, id: \.self) { function in
                        row(function, bindings[function] ?? [])
                        Divider()
                    }
                }
            }
            HStack {
                Text(recording == nil ? ManagerText.keyNote : ManagerText.commandNote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(ManagerText.resetKeys, action: reset)
                    .disabled(model.preferences.keys == nil)
            }
        }
        .padding()
        .onDisappear(perform: stop)
        .onChange(of: active) { if !active { stop() } }
        .sheet(item: $conflict) { item in
            VStack(spacing: 20) {
                Text(ManagerText.moveKey(Keys.labels[item.id]!, Keys.labels[item.from] ?? item.from,
                                         Keys.labels[item.to]!))
                HStack {
                    Button(DeviceText.cancel) { conflict = nil }.keyboardShortcut(.cancelAction)
                    Button(ManagerText.move) {
                        assign(item.id, to: item.to)
                        conflict = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
        }
    }

    private func row(_ function: String, _ keys: [String]) -> some View {
        HStack {
            Text(Keys.labels[function]!).frame(width: 96, alignment: .leading)
            if keys.isEmpty {
                Text(ManagerText.noKeys).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(keys, id: \.self) { key in
                            HStack(spacing: 4) {
                                let label = Keys.labels[key] ?? key
                                Text(label)
                                Button(ManagerText.dropKey(label), systemImage: "xmark.circle.fill") {
                                    assign(key, to: nil)
                                }
                                .buttonStyle(.plain)
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if recording == function {
                Text(ManagerText.recording).foregroundStyle(.tint)
            } else {
                Button(ManagerText.addKey) { record(function) }
                    .accessibilityLabel(ManagerText.addKeyTo(Keys.labels[function]!))
            }
        }
        .frame(height: 26)
    }

    private func record(_ function: String) {
        recording = function
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { event in
            if event.type != .keyDown && event.type != .flagsChanged {
                stop()
                return event
            }
            if event.modifierFlags.contains(.command) { return event }
            guard let key = Keys.codes[event.keyCode] else { return event }
            if event.type == .flagsChanged && !pressed(key, event.modifierFlags) { return event }
            stop()
            if let owner = map.owner(of: key) {
                if owner != function { conflict = Conflict(id: key, from: owner, to: function) }
            } else {
                assign(key, to: function)
            }
            return nil
        }
    }

    // As in input_map.h, use device flags to distinguish releases while the opposite side is held.
    private func pressed(_ key: String, _ flags: NSEvent.ModifierFlags) -> Bool {
        let (left, right, mask): (UInt, UInt, NSEvent.ModifierFlags)
        if key.hasSuffix("Shift") { (left, right, mask) = (0x2, 0x4, .shift) }
        else if key.hasSuffix("Control") { (left, right, mask) = (0x1, 0x2000, .control) }
        else { (left, right, mask) = (0x20, 0x40, .option) }
        let sides = flags.rawValue & (left | right)
        return sides == 0 ? flags.contains(mask) : sides & (key.hasPrefix("Left") ? left : right) != 0
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    private func assign(_ key: String, to function: String?) {
        var edited = map
        edited.assign(key, to: function)
        model.setKeys(edited.custom, undo: undo, action: ManagerText.keyAction)
    }

    private func reset() {
        var edited = map
        edited.reset()
        model.setKeys(edited.custom, undo: undo, action: ManagerText.resetKeyAction)
    }
}

extension Manager {
    func setKeys(_ keys: KeyMap.Bindings?, undo: UndoManager?, action: String) {
        let previous = preferences.keys
        undo?.registerUndo(withTarget: self) { [weak undo] model in
            model.setKeys(previous, undo: undo, action: action)
        }
        undo?.setActionName(action)
        preferences.keys = keys
    }
}

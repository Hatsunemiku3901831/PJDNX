// The in-game menu, opened by the gamepad's menu button (DmGamepad.m): the controller layout, then the settings-screen settings the running game takes at once
// (front_ios.m dm_setting_live), grouped as on the settings screen but without its headings, one row each, so the menu stays short over the game (its text size is fixed: front_ios.m
// startGame). A pick is saved as Play saves it (LauncherModel.choose), so the settings screen shows it at the next start; a setting an env file fixes is shown, not changed. Settings
// that need the next start (language, pipelines, the frame rate and so on), and ranges without live support, stay on the settings screen, which the menu's title points to.
import UIKit

var gameMenuModel: LauncherModel?   // the settings screen's model (Launcher.swift); nil in an app without one: the menu has the layout only

// Front ends supply DM_GAME_MENU_TEXT in this order. Keep each position stable for older front ends.
enum GameMenuText: Int, CaseIterable {
    case moreSettings, controllerLayout, tap, fixedSetting, screenshot, touchControls

    var english: String {
        switch self {
        case .moreSettings: return "More settings on the start screen"
        case .controllerLayout: return "Controller layout"
        case .tap: return "Tap"
        case .fixedSetting: return "Set in env.txt"
        case .screenshot: return "Take Screenshot"
        case .touchControls: return "Touch controls"
        }
    }

    static func line(_ label: GameMenuText, in payload: String?) -> String {
        let lines = (payload ?? "").replacingOccurrences(of: "\\n", with: "\n").components(separatedBy: "\n")
        guard label.rawValue < lines.count else { return label.english }
        let text = lines[label.rawValue].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? label.english : text
    }

    var text: String { Self.line(self, in: getenv("DM_GAME_MENU_TEXT").flatMap { String(validatingCString: $0) }) }
}

@_cdecl("dm_game_menu")
public func dmGameMenu() -> UnsafeMutableRawPointer {
    let title = gameMenuModel != nil ? GameMenuText.moreSettings.text : ""
    let menu = UIMenu(title: title, children: [UIDeferredMenuElement.uncached { done in done(gameMenuItems()) }])   // built each time it opens, so it shows the current choices
    return Unmanaged.passRetained(menu).toOpaque()
}

private func gameMenuItems() -> [UIMenuElement] {
    var controls: [UIMenuElement] = []
    if dm_pad_tap_offered() {
        let tapOn = dm_pad_tap()
        controls.append(UIAction(title: GameMenuText.tap.text, state: tapOn ? .on : .off) { _ in dm_pad_tap_set(!tapOn) })
    }
    if dm_pad_custom_offered() { controls.append(touchControlsMenu()) }
    var items: [UIMenuElement] = []
    var placed = false
    if let m = gameMenuModel {
        for section in m.sections {
            var rows: [UIMenuElement] = section == "Controls" ? controls : []
            if section == "Controls" { placed = true }
            for s in m.rows(in: section) where dm_setting_live(s.env, nil) {
                if s.kind == "choice" || s.kind == "toggle" {
                    rows.append(gameMenuRow(m, s))
                } else if let range = gameMenuRange(m, s) {
                    rows.append(range)
                }
            }
            if !rows.isEmpty { items.append(UIMenu(options: .displayInline, children: rows)) }
        }
    }
    if !placed && !controls.isEmpty { items.insert(UIMenu(options: .displayInline, children: controls), at: 0) }
    // First, above the layout and the settings: it is the one mid-game action a player reaches for often
    let shot = UIAction(title: GameMenuText.screenshot.text, image: UIImage(systemName: "camera")) { _ in front_screenshot_take() }
    items.insert(UIMenu(options: .displayInline, children: [shot]), at: 0)
    #if PJD_DEVMODS
    let mods = UIAction(title: "MOD 管理", image: UIImage(systemName: "square.stack.3d.up")) { _ in pjdShowMods() }
    items.insert(UIMenu(options: .displayInline, children: [mods]), at: 1)
    #endif
    return items
}

private func touchControlsMenu() -> UIMenu {
    let curScale = dm_pad_scale()
    let scales = [80, 100, 120].map { pct in
        UIAction(title: "\(pct)%", state: curScale == pct ? .on : .off) { _ in dm_pad_scale_set(Int32(pct)) }
    }
    let size = UIMenu(title: "大小", options: .singleSelection, children: scales)
    let curOpacity = dm_pad_opacity()
    let opacities = [25, 50, 75, 100].map { pct in
        UIAction(title: "\(pct)%", state: curOpacity == pct ? .on : .off) { _ in dm_pad_opacity_set(Int32(pct)) }
    }
    #if PJD_ENSEMBLE
    let opacityTitle = "不透明度", swapTitle = "交换 ○/× 和 △/□", resetTitle = "重置全部触控设置"
    #else
    let opacityTitle = "透明度", swapTitle = "交换 A/B 和 X/Y", resetTitle = "重置"
    #endif
    let opacity = UIMenu(title: opacityTitle, options: .singleSelection, children: opacities)
    let swapOn = dm_pad_swap_face()
    let swap = UIAction(title: swapTitle, state: swapOn ? .on : .off) { _ in dm_pad_swap_face_set(!swapOn) }
    let toggles = [(Int32(0), "左摇杆"), (Int32(1), "方向键"), (Int32(2), "右摇杆"), (Int32(3), "L3 / R3")].map { id, title in
        let on = dm_pad_control_shown(id)
        return UIAction(title: title, state: on ? .on : .off) { _ in dm_pad_control_set(id, !on) }
    }
    var groups: [UIMenuElement] = [
        UIMenu(options: .displayInline, children: [size, opacity]),
        UIMenu(options: .displayInline, children: [swap] + toggles)
    ]
    #if PJD_ENSEMBLE
    let edit = UIAction(title: "编辑按键布局", image: UIImage(systemName: "square.and.pencil")) { _ in
        pjd_edit_pad()
    }
    groups.insert(UIMenu(options: .displayInline, children: [edit]), at: 0)
    #endif
    if dm_pad_custom_changed() {
        groups.append(UIMenu(options: .displayInline, children: [
            UIAction(title: resetTitle, attributes: .destructive) { _ in dm_pad_custom_reset() }
        ]))
    }
    return UIMenu(title: GameMenuText.touchControls.text, children: groups)
}

private func gameMenuRow(_ m: LauncherModel, _ s: Setting) -> UIMenuElement {
    let now = m.values[s.env] ?? s.def, fixed = m.fixed.contains(s.env)
    let attributes: UIMenuElement.Attributes = fixed ? .disabled : []
    func pick(_ v: String) { m.choose(s, v); _ = dm_setting_live(s.env, v) }
    if s.kind == "toggle" {
        let a = UIAction(title: menuLabel(s), attributes: attributes, state: now == s.onValue ? .on : .off) { _ in pick(now == s.onValue ? s.offValue : s.onValue) }
        if fixed { a.subtitle = GameMenuText.fixedSetting.text }
        return a
    }
    let options = offeredOptions(s, current: now)
    let current = options.first { $0[0] == now }?[1].mapMenuText ?? now
    let actions = options.map { o in UIAction(title: o[1].mapMenuText, attributes: attributes, state: o[0] == now ? .on : .off) { _ in pick(o[0]) } }
    return UIMenu(title: menuLabel(s), subtitle: fixed ? "\(current) · \(GameMenuText.fixedSetting.text)" : nil, options: .singleSelection, children: actions)
}

private func gameMenuRange(_ m: LauncherModel, _ s: Setting) -> UIMenuElement? {
    guard let spec = s.rangeSpec else { return nil }
    let now = m.values[s.env] ?? s.def
    if m.fixed.contains(s.env) {
        let label = s.validRangeValue(now).map { m.rangeLabel(s, $0) } ?? now
        let action = UIAction(title: menuLabel(s), attributes: .disabled) { _ in }
        action.subtitle = "\(label) · \(GameMenuText.fixedSetting.text)"
        return action
    }
    let span = (spec.bounds.upperBound - spec.bounds.lowerBound) / spec.step
    guard span.isFinite, let steps = Int(exactly: span.rounded()), (1...100).contains(steps) else { return nil }
    let actions = (0...steps).map { i in
        let raw = min(spec.bounds.upperBound, spec.bounds.lowerBound + Double(i) * spec.step)
        let n = abs(raw) < 1e-9 ? 0.0 : raw
        let value = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), n)
        let selected = abs((Double(now) ?? .nan) - n) < 1e-6
        return UIAction(title: m.rangeLabel(s, n), state: selected ? .on : .off) { _ in
            m.choose(s, value)
            _ = dm_setting_live(s.env, value)
        }
    }
    return UIMenu(title: menuLabel(s), options: .singleSelection, children: actions)
}


private func menuLabel(_ s: Setting) -> String {
    #if PJD_ENSEMBLE
    let labels: [String: String] = [
        "DM_OPMODE": "主机模式", "DM_AUDIO_MUTE": "静音",
        "DM_VIEWPORT_CUSTOM": "自定义画面", "DM_VIEWPORT_SCALE": "画面大小",
        "DM_VIEWPORT_X": "水平位置", "DM_VIEWPORT_Y": "垂直位置",
        "DM_ROTATION": "屏幕方向", "DM_SHOW_FPS": "显示帧率",
        "DM_TOUCH_HAPTICS": "触控反馈", "DM_RUMBLE": "游戏振动"
    ]
    return labels[s.env] ?? s.label
    #else
    return s.label
    #endif
}

private extension String {
    var mapMenuText: String {
        #if PJD_ENSEMBLE
        let labels = ["Docked": "主机模式", "Handheld": "掌机模式",
                      "Automatic": "自动", "Landscape": "横屏", "Portrait": "竖屏"]
        return labels[self] ?? self
        #else
        return self
        #endif
    }
}

import Foundation

/// What this start may do with the data directory, and the environment the host needs for it.
public struct DeviceBoot {
    public enum State: String { case ready, empty, prepare, broken }
    public let state: State
    public let environment: [String: String]
    public let message: String?
    public let mounted: [String]

    public init(_ home: DeviceHome) {
        let content = GameContent(home)
        if !content.installed.contains("romfs") && !content.wrong.contains(where: { $0.name == "romfs" }) {
            state = .empty
            message = "还没有导入游戏。"
        } else if !content.wrong.isEmpty {
            state = .broken
            message = content.wrong.map { name, reason in
                name == "romfs" ? "本体：\(reason)" : "DLC \(name)：\(reason)"
            }.joined(separator: "；")
        } else if !DeviceBase.isCurrent(home, installed: content.installed) {
            state = .prepare
            message = "游戏内容变了，要重新整理一次。"
        } else {
            state = .ready
            let layers: [(kind: String, root: URL)]
            do {
                layers = try mountedLayers(home.mods, base: baseManifest)
                message = nil
            } catch {
                layers = []
                let reason = importReason(error)
                message = reason
                try? reason.write(to: home.mods.appendingPathComponent("boot-error.txt"),
                                  atomically: true, encoding: .utf8)
            }
            var env = [
                "DM_ROMFS": GameContent.url(home, "romfs").path,
                "DM_AOC_DIR": home.aoc.path,
                "DM_ROMFS_OVERLAY": overlayPath(layers.map(\.root), base: home.base, installed: content.installed),
                "PJD_EXTENSION_DB": home.records.path,
                "PJD_MANIFEST": baseManifest,
            ]
            for (kind, root) in layers { env["PJD_DEVICE_" + kind.uppercased()] = root.path }
            environment = env
            mounted = layers.map { $0.root.lastPathComponent }
            return
        }
        environment = [:]
        mounted = []
    }
}

package func overlayPath(_ layers: [URL], base: URL, installed: [String]) -> String {
    var paths = layers.reversed().map { $0.appendingPathComponent("romfs").path }
    // The base lists hair 575, but only DLC 11 supplies its model and needs that row.
    if !installed.contains("11") { paths.append(base.appendingPathComponent("without-11/romfs").path) }
    return (paths + [base.appendingPathComponent("MOD/romfs").path]).joined(separator: ":")
}

package func mountedLayers(_ mods: URL, base: String) throws -> [(kind: String, root: URL)] {
    let file = mods.appendingPathComponent("current")
    var info = stat()
    if lstat(file.path, &info) != 0 && errno == ENOENT { return [] }
    guard let current = try? JSON.read(file.path), case .object = current else {
        throw ModKitError("current 无法读取")
    }
    let songs = current.get("layer") != nil || current.get("manifest") != nil ? current : nil
    let parts = [
        ("layer", "", songs),
        ("scenes", "场景层：", current.get("scenes")),
        ("costumes", "衣装层：", current.get("costumes")),
        ("resources", "资源层：", current.get("resources")),
    ]
    var layers = [(kind: String, root: URL)]()
    for (kind, prefix, part) in parts {
        guard let part else { continue }
        let root = try checkedLayer(mods, part, base: base, prefix: prefix)
        layers.append((kind, root))
    }
    return layers
}

private func checkedLayer(_ mods: URL, _ part: JSON, base: String, prefix: String) throws -> URL {
    guard let name = try? part["layer"].text, let manifest = try? part["manifest"].text else {
        throw ModKitError(prefix + "current 无法读取")
    }
    let root = mods.appendingPathComponent("Layers").appendingPathComponent(name)
    guard let data = try? Data(contentsOf: root.appendingPathComponent("layer.json")), sha256(data) == manifest else {
        throw ModKitError(prefix + "layer.json 与记录的摘要不符")
    }
    guard let doc = try? JSON.parse(data, name: "layer.json"),
          (try? doc["format"].text) == "pjdios-device-layer/1", let files = try? doc["files"].pairs else {
        throw ModKitError(prefix + "设备层的格式不符")
    }
    guard (try? doc["base"].text) == base else {
        throw ModKitError(prefix + "应用更新过，要再点一次“应用更改”")
    }
    for (path, row) in files {
        var info = stat()
        guard lstat(root.appendingPathComponent(path).path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              Int(info.st_size) == (try? row["bytes"].integer) else {
            throw ModKitError(prefix + "文件不符：\(path)")
        }
    }
    return root
}

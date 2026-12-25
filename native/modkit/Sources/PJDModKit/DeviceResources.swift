import Foundation

private let costumePreview = #/2d/spr_(?:sel_md\d+cmn|cmnitm_thmb\d+)\.farc/#
private let managed = [
    "pv_db.txt", "pv_field.txt", "gm_module_tbl.farc", "gm_customize_item_tbl.farc", "gm_pv_list_tbl.farc",
    "chritm_prop.farc", "str_array.bin", "obj_db.bin", "tex_db.bin", "spr_db.bin", "aet_db.bin", "mot_db.farc",
    "opd_db.txt", "fontmap.farc", "osage_setting.txt", "module_info.txt", "customize_item_info.txt",
]
private let unsupported = ModKitError("暂时不支持替换这类文件")

private enum Resource {
    case copy
    case archive([(String, [Data])], compressed: Bool)
    case model(DeviceModelGroup, old: [Int], cuts: [Int], note: String?)
}

package func convertResources(base: URL, folder: URL, out: URL, taken: JSON, costumes: Bool) throws -> JSON {
    let (config, roots) = try sources(folder)
    let pack = try DevicePackFiles(folder, config: config, roots: roots)
    let facts = try DeviceFacts(base.appendingPathComponent("files"))
    let doc = try JSON.read(base.appendingPathComponent("base.json").path)
    let (answer, part) = try convertResources(pack, facts: facts, out: out, taken: taken, costumes: costumes,
                                              complete: allImagesMounted(doc))
    try part?.save(out.appendingPathComponent("part.json").path)
    return answer
}

func allImagesMounted(_ doc: JSON) throws -> Bool {
    try doc["mounts"].items.count == tables["images"].items.count
}

func convertResources(_ pack: DevicePackFiles, facts: DeviceFacts, out: URL, taken: JSON, costumes: Bool,
                      complete: Bool, step: DeviceStep = { _, _, _, _ in }) throws -> (answer: JSON, part: JSON?) {
    let groups = Dictionary(facts.groups.values.map { ($0.archive.lowercased(), $0) }, uniquingKeysWith: { _, b in b })
    var output = DeviceOutput(root: out), rows = [JSON](), skipped = [(reason: String, paths: [String])]()
    var models = [(key: String, group: DeviceModelGroup, cuts: [Int])](), old = [Int]()
    var done = 0, bytes = 0, chinese = false
    func progress(wrote: Bool) throws {
        if wrote { bytes += try output.files.last!.1["bytes"].integer }
        done += 1
        try step("资源", done, pack.keys.count, bytes)
    }
    func skip(_ reason: String, _ path: String) {
        if let i = skipped.firstIndex(where: { $0.reason.utf8.elementsEqual(reason.utf8) }) {
            skipped[i].paths.append(path)
        } else {
            skipped.append((reason, [path]))
        }
    }

    for key in pack.keys {
        let queued = models.count, written = output.files.count
        try autoreleasepool {
            if costumes && key.wholeMatch(of: costumePreview) != nil { return }
            let file = pack.files[key]!
            guard let path = facts.paths[key] else {
                if !costumes {
                    let reason = complete ? "日版没有这些文件" : "日版没有这些文件，或者带它们的 DLC 还没装。装了以后重新导入这个包"
                    skip(reason, file.path)
                }
                return
            }
            let resource: Resource
            do { resource = try check(key, pack: pack, facts: facts, groups: groups) }
            catch {
                skip(importReason(error), file.path)
                return
            }
            var notes = [String]()
            switch resource {
            case .copy:
                try output.copy(path, from: file.url)
            case let .archive(members, compressed):
                try output.put(path, members, compressed: compressed)
            case let .model(group, textures, cuts, note):
                models.append((key, group, cuts))
                old += textures
                if let note { notes.append(note) }
            }
            rows.append(["path": .string(path), "notes": .strings(notes)])
            if facts.chinese.contains(key) { chinese = true }
        }
        if models.count == queued { try progress(wrote: output.files.count > written) }
    }

    var seen = Set<Int>()
    let unique = old.filter { seen.insert($0).inserted }
    let ranges = try taken.items.map { try $0.items.map { try $0.integer } }
    let first = firstFit(ranges, from: firstNumbers["textures"]!, count: unique.count)
    let ids = Dictionary(zip(unique, first...), uniquingKeysWith: { a, _ in a })
    for (key, group, cuts) in models {
        try autoreleasepool {
            try output.writeModel(pack.read(key), to: facts.paths[key]!, group: group, ids: ids, cuts: cuts)
        }
        try progress(wrote: true)
    }
    let answer: JSON = [
        "resources": .array(rows), "notes": .strings(chinese ? ["界面里的中文图片会换成包里的图片"] : []),
        "skipped": .array(skipped.map { ["reason": .string($0.reason), "paths": .strings($0.paths)] }),
    ]
    let part: JSON = ["format": .string("pjdios-device-resources/1"), "files": .object(output.files),
                      "numbers": ["textures": .array([.int(first), .int(first + ids.count)])]]
    return (answer, rows.isEmpty ? nil : part)
}

private func check(_ key: String, pack: DevicePackFiles, facts: DeviceFacts,
                   groups: [String: DeviceModelGroup]) throws -> Resource {
    if managed.contains(where: key.hasSuffix) || key.hasPrefix("2d/spr_fnt_") || key.hasPrefix("2d/spr_sel_pvtmb") {
        throw ModKitError("由歌曲和衣装合并生成，不能替换")
    }
    if key.hasPrefix("script/") { throw ModKitError("谱面改动不收") }
    if key.hasPrefix("sound/song/") { throw ModKitError("原曲音频不收") }
    let path = key as NSString, folder = path.deletingLastPathComponent
    let raw = try pack.read(key)
    switch (folder, path.pathExtension) {
    case ("2d", "farc") where path.lastPathComponent.hasPrefix("spr_"):
        let member = String(path.lastPathComponent.dropLast(5)) + ".bin"
        guard let want = facts.sprites[member] else { throw unsupported }
        return try atlas(raw, member: member, want: want)
    case ("objset", "farc"):
        guard let group = groups[path.lastPathComponent] else { throw unsupported }
        return try model(raw, group: group, textures: facts.textures)
    case ("sound", "farc"), ("auth_3d", "farc"):
        let archive = try DeviceArchive(raw)
        let missing = missingNames(facts.archives[key]!, archive.names)
        let label = folder == "sound" ? "音效" : "成员"
        try require(missing.isEmpty, "缺少\(label)：\(listed(missing))")
        if archive.kind == "FArc" { return .copy }
        let members = try archive.names.enumerated().map { i, name in (name, [try archive.data(i)]) }
        return .archive(members, compressed: false)
    case ("sound/bgm", "ogg"):
        try require(raw.starts(with: "OggS".utf8) && raw.dropFirst(28).starts(with: "\u{1}vorbis".utf8),
                    "不是 Ogg Vorbis")
    case ("light_param", "txt"), ("stage_param", "txt"), ("ibl", "ibl"), ("add_param", "adp"):
        break
    case (_, "txt") where key.hasPrefix("pv_param/"):
        break
    default:
        throw unsupported
    }
    return .copy
}

private func missingNames(_ want: [String], _ names: [String]) -> [String] {
    let have = Set(names.map { Data($0.utf8) })
    return want.filter { !have.contains(Data($0.utf8)) }
}

private func listed(_ names: [String]) -> String {
    names.prefix(4).joined(separator: "、")
}

private func atlas(_ raw: Data, member: String, want: [String]) throws -> Resource {
    let archive = try DeviceArchive(raw), body = try archive.member(member)
    let sprites = try DeviceSprites(body)
    let missing = missingNames(want, sprites.names)
    try require(missing.isEmpty, "缺 \(missing.count) 张图：\(listed(missing))")
    let same = sprites.names.elementsEqual(want) { $0.utf8.elementsEqual($1.utf8) }
        && archive.names.contains { $0.utf8.elementsEqual(member.utf8) }
    let parts = try same ? [body] : sprites.arranged(want).parts
    let size = parts.reduce(0) { $0 + $1.count }
    try require(size <= 192 << 20, "图集展开 \(size >> 20) MB，超过 192 MB")
    return same ? .copy : .archive([(member, parts)], compressed: true)
}

private func model(_ raw: Data, group: DeviceModelGroup, textures: Set<Int>) throws -> Resource {
    let archive = try DeviceArchive(raw)
    let object = try archive.member(group.object), texture = try archive.member(group.texture)
    let model = try DeviceModel(object)
    let have = Dictionary(grouping: model.meshes, by: \.id).mapValues { rows in
        Set(rows.map { Data($0.name.uppercased().utf8) })
    }
    let missing = group.meshes.filter { have[$0.id]?.contains(Data($0.name.utf8)) != true }.map(\.name)
    try require(missing.isEmpty, "网格对不上：\(listed(missing))")
    let outlines = try DeviceTextures(texture).outlines
    let cuts = shrink([outlines], [Array(repeating: 0, count: outlines.count)])
    let old = model.textures.filter { !textures.contains($0) }
    return .model(group, old: old, cuts: cuts[0], note: shrinkNote([outlines], cuts))
}

private extension DeviceOutput {
    mutating func writeModel(_ raw: Data, to path: String, group: DeviceModelGroup, ids: [Int: Int],
                             cuts: [Int]) throws {
        let archive = try DeviceArchive(raw)
        let model = try DeviceModel(archive.member(group.object)).renumbered(ids)
        let textures = try DeviceTextures(archive.member(group.texture)).dropping(cuts)
        try put(path, [(group.object, [model]), (group.texture, textures.parts)])
    }
}

import Foundation

package func presetPacks(_ rows: [JSON]) throws -> [JSON] {
    let packs = try rows.map { row in
        guard let slot = try Int(row["slot"].text) else { throw ModKitError("invalid eden144.tsv slot") }
        return try row.merging(["slot": .int(slot)])
    }
    try require(packs.count == 144, "eden144.tsv must select exactly 144 packs")
    return packs
}

extension MergeInputs {
    package func songSelection(_ root: URL) throws -> JSON {
        var files = try edenPacks.map { try root.appendingPathComponent("ready/songs/\($0["id"].text)/pack.json") }
        files.append(modules.appendingPathComponent("pack.json"))
        files.append(voicesReady(root, wide: true).appendingPathComponent("voices.json"))
        let missing = files.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true }
        if !missing.isEmpty {
            let paths = missing.map { "PosixPath(\(repr($0.path)))" }.joined(separator: ", ")
            throw ModKitError("Eden 144 缺少 \(missing.count) 份本地素材声明，路径为 [\(paths)]")
        }
        return try ["format": .string("a1-selection/1"), "target": jpTarget, "purpose": .string(fixedLab),
                    "packs": .array(edenPacks), "assets": presetTables["MODULES"]]
    }

    package func prepareEden(_ root: URL, out: URL?) throws -> JSON {
        guard let out else {
            try require(digest(preset.appendingPathComponent("manifest.json").path) == edenManifest,
                        "unexpected preset cache: \(preset.path)")
            return [:]
        }
        let selection = try songSelection(root)
        _ = try buildFixed(selection, root: root, out: out)
        let parent = try digest(out.appendingPathComponent("manifest.json").path)
        let voices = try voiceSelection(parent, voices: presetTables["VOICES"].text)
        let (base, db, added) = try voiceSource(out, root: root, selected: voices, name: "modules", parentLock: parent)
        let report = try applyVoices(out, root: root, parent: base, selected: voices, db: db, added: added.count)
        let hash = try report["manifest"].text
        try require(hash == edenManifest, "Eden 144 manifest mismatch: \(hash)")
        return try ["files": .int(base["files"].pairs.count), "manifest": voices["parent"]]
    }
}

package struct MacProduct {
    let variant: String, parent: URL, count: Int, pinned: String, inputs: MergeInputs

    package init(_ variant: String, parent: URL, inputs: MergeInputs) throws {
        self.variant = variant
        self.parent = parent
        self.inputs = inputs
        let entry = try presetTables["PRODUCTS"][variant].items
        count = try entry[1].integer
        pinned = try entry[2].text
    }

    private func overlay(_ source: JSON, active: JSON) throws -> (rules: JSON, doc: JSON) {
        let font = try inputs.chineseFont().plan(parent).files()
        return try localized(variant, source: source, active: active, parent: pinned, font: font)
    }

    package func expected() throws -> String {
        if count == 0 { return pinned }
        let manifest = parent.appendingPathComponent("manifest.json").path
        try require(digest(manifest) == pinned, "unexpected parent manifest")
        let source = try JSON.read(manifest), rules = try JSON.read(parent.appendingPathComponent("rules/active.json").path)
        try require(fingerprint(rules) == source["rules"].text, "parent rules changed")
        return try sha256(overlay(source, active: rules).doc.stored)
    }

    package func prepare(_ live: URL) throws -> JSON {
        let source = try validateOutput(parent, expected: pinned, profile: inputs.profile)
        try require(source["packs"].items.count == count, "fixed selection changed")
        if count == 0 { return ["mod": .string(parent.path)] }
        let active = try JSON.read(parent.appendingPathComponent("rules/active.json").path)
        let (rules, doc) = try overlay(source, active: active)
        let manifest = live.appendingPathComponent("manifest.json")
        if (try? manifest.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
           try JSON.read(manifest.path).matches(doc) {
            _ = try validateOutput(live, expected: sha256(doc.stored), profile: inputs.profile)
            return ["mod": .string(live.path)]
        }
        return ["rules": rules, "doc": doc]
    }

    package func publish(_ out: URL, rules: JSON, doc: JSON) throws {
        let mod = out.appendingPathComponent("MOD")
        try FileManager.default.copyItem(at: parent, to: mod)
        let sprites = try inputs.applySprites(mod, wide: false, fromJP: false)
        try require(Set(sprites) == Set(localizedSprites.map(\.1)), "wrong Simplified Chinese overlay")
        try require(applyFont(inputs.chineseFont().plan(mod).files(), to: mod) == [fontPath], "wrong font overlay")
        try rules.save(mod.appendingPathComponent("rules/active.json").path)
        let path = mod.appendingPathComponent("manifest.json").path
        try doc.save(path)
        let hash = try digest(path)
        try require(validateOutput(mod, expected: hash, profile: inputs.profile).matches(doc), "different published product")
        let songs = try JSON.read(mod.appendingPathComponent("catalog/songs.json").path).items
        let charts = try songs.reduce(0) { try $0 + $1["charts"].pairs.count }
        let report: JSON = try [
            "parent": .string(pinned), "manifest": .string(hash), "upstream": presetTables["MAC_PIN"],
            "language": .string(language), "extra": .int(count), "files": .int(doc["files"].pairs.count),
            "rules": doc["rules"], "charts": .int(charts),
        ]
        try report.save(out.appendingPathComponent("report.json").path)
    }
}

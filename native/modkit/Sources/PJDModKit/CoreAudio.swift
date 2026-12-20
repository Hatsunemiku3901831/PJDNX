import Foundation

private let voiceDB = "romfs/" + databasePath
private let voiceAudio = "romfs/" + switchRoot + "sound/song/"

package func voicesReady(_ root: URL, wide: Bool) -> URL {
    root.appendingPathComponent("ready/assets/" + (wide ? "eden-core-voices-full" : "eden-core-voices"))
}

package func voiceSelection(_ parent: String, voices: String) -> JSON {
    ["format": .string("core-voices-selection/1"), "purpose": .string(voicePurpose), "target": jpTarget,
     "parent": .string(parent), "voices": .string(voices)]
}

package func readPins(_ rows: [JSON]) throws -> [JSON] {
    var counts = [Int:Int](), pins = [JSON]()
    for row in rows {
        guard let pv = try Int(row["pv"].text), let index = try Int(row["index"].text) else {
            throw ModKitError("bad Core alternate pin")
        }
        let name = try row["file"].text, sha = try row["sha256"].text
        counts[pv, default: 0] += 1
        let prefix = String(format: "pv_%03d_", pv)
        try require(counts[pv] == index && name.hasPrefix(prefix)
                    && name.dropFirst(prefix.count).wholeMatch(of: #/[a-z0-9_]+\.ogg/#) != nil
                    && sha.wholeMatch(of: #/[a-f0-9]{64}/#) != nil, "bad Core alternate pin")
        pins.append(.array([.int(pv), .string(name), .string(sha)]))
    }
    return pins
}

package func voiceFiles(_ wide: Bool) throws -> [JSON] {
    try baseTables["voices"].items[wide ? 1 : 0].items
}

private struct VoiceTrack {
    let pv: Int, name: String, sha: String

    init(_ pin: JSON) throws {
        let fields = try pin.items
        pv = try fields[0].integer
        name = try fields[1].text
        sha = try fields[2].text
    }

    var report: JSON { ["pv": .int(pv), "file": .string(name), "sha256": .string(sha)] }
}

package func withVoiceRows(_ original: Data, data: JSON, wide: Bool) throws -> (Data, VoiceRows) {
    var payloads = [Int:JSON]()
    for track in try data["tracks"].items {
        let pv = try track["pv"].integer, fields = try track["fields"]
        if let current = payloads[pv] {
            try require(current.matches(fields), "conflicting group metadata")
        } else { payloads[pv] = fields }
    }
    let tracks = try voiceFiles(wide).map(VoiceTrack.init)
    var groups = [VoiceGroup](), seen = Set<Int>()
    for track in tracks where seen.insert(track.pv).inserted {
        let names = tracks.filter { $0.pv == track.pv }.map(\.name)
        guard let record = payloads[track.pv] else { throw ModKitError("missing voice group \(track.pv)") }
        let fields = try record.pairs.map { ($0.0, try $0.1.text) }
        groups.append(VoiceGroup(track.pv, names: names, fields: fields))
    }
    return try addVoices(original, groups: groups)
}

extension MergeInputs {
    package func voiceSource(_ base: URL, root: URL, selected: JSON, name: String, parentLock: String)
        throws -> (JSON, Data, VoiceRows) {
        let wide = name == "modules", folder = voicesReady(root, wide: wide)
        let data = try JSON.read(folder.appendingPathComponent("voices.json").path)
        try require(data["format"].text == "core-voices/1" && data["source"].text == presetTables["SOURCE"].text
                    && selected.matches(voiceSelection(parentLock, voices: fingerprint(data))), "stale voice selection")
        let pins = try voiceFiles(wide), tracks = try pins.map(VoiceTrack.init)
        try require(Set(inventory(folder.path)) == Set(["voices.json"] + tracks.map(\.name)), "extra assets")
        let actual = try data["tracks"].items.map { try JSON.array([$0["pv"], $0["name"], $0["sha256"]]) }
        try require(JSON.array(actual).matches(.array(pins)), "unexpected alternate selection")
        let parent = try validateOutput(base, expected: selected["parent"].text, profile: profile)
        let purpose = ["extended","modules"].contains(name) ? fixedLab : "static-cover-test"
        try require(parent["purpose"].text == purpose, "not the selected cover experiment")
        for track in tracks {
            try require(digest(folder.appendingPathComponent(track.name).path) == track.sha
                        && parent["files"].get(voiceAudio + track.name) == nil, "bad alternate file")
        }
        let (db, added) = try withVoiceRows(Data(contentsOf: base.appendingPathComponent(voiceDB)), data: data, wide: wide)
        return (parent, db, added)
    }

    package func applyVoices(_ out: URL, root: URL, parent: JSON, selected: JSON, db: Data, added: Int) throws -> JSON {
        try db.write(to: out.appendingPathComponent(voiceDB))
        let wide = parent.get("assets") != nil, folder = voicesReady(root, wide: wide)
        for track in try voiceFiles(wide).map(VoiceTrack.init) {
            try FileManager.default.copyItem(at: folder.appendingPathComponent(track.name),
                                             to: out.appendingPathComponent(voiceAudio + track.name))
        }
        try parent.merging(["purpose": .string(voicePurpose), "coreAudio": selected, "files": payloadFiles(out.path)])
            .save(out.appendingPathComponent("manifest.json").path)
        return try verifyVoices(out, parent: parent, selected: selected, db: db, added: added)
    }

    package func verifyVoices(_ out: URL, parent: JSON, selected: JSON, db: Data, added: Int) throws -> JSON {
        let doc = try validateOutput(out, expected: nil, profile: profile)
        let expected = try parent.merging(["purpose": .string(voicePurpose), "coreAudio": selected, "files": doc["files"]])
        try require(doc.matches(expected), "manifest or rules differ from selection")
        let files = try Dictionary(uniqueKeysWithValues: doc["files"].pairs)
        for (name, record) in try parent["files"].pairs where name != voiceDB {
            try require(files[name]?.matches(record) == true, "modified original asset \(name)")
        }
        try require(Data(contentsOf: out.appendingPathComponent(voiceDB)) == db, "alternate database mismatch")
        let tracks = try voiceFiles(parent.get("assets") != nil).map(VoiceTrack.init)
        for track in tracks {
            try require(files[voiceAudio + track.name]?["sha256"].text == track.sha, "changed alternate \(track.name)")
        }
        let bytes = try files.values.reduce(0) { try $0 + $1["bytes"].integer }
        return try [
            "format": .string("core-voices-readback/1"), "parent": selected["parent"],
            "manifest": .string(digest(out.appendingPathComponent("manifest.json").path)),
            "newFields": .int(added), "files": .int(files.count), "bytes": .int(bytes),
            "unchangedFiles": .int(parent["files"].pairs.count - 1), "voices": .array(tracks.map(\.report)),
        ]
    }
}

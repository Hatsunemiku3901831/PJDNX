import Foundation
import PJDModKit

private extension JSON {
    var properties: Properties { get throws { try entryPairs.map { ($0.0, try $0.1.text) } } }
    var macProduct: MacProduct {
        get throws { try MacProduct(self["variant"].text, parent: url("parent"), inputs: mergeInputs) }
    }

    func storeVoices(_ result: (Data, VoiceRows)) throws -> JSON {
        try result.0.write(to: url("dbPath"))
        let dir = try url("addedPath")
        for (i, (key, value)) in result.1.enumerated() {
            try key.write(to: dir.appendingPathComponent("k\(i)"))
            try value.write(to: dir.appendingPathComponent("v\(i)"))
        }
        return ["count": .int(result.1.count)]
    }
}

private func orderedProperties(_ entries: Properties) -> JSON {
    .array(entries.map { .strings([$0.0, $0.1]) })
}

let presetCommands: [String:Operation] = [
    "fixed-build": { request in
        try request.mergeInputs.buildFixed(request["selection"], root: request.url("root"), out: request.url("out"))
    },
    "fixed-baseline": { _ in baselineSelection },
    "eden-preset-packs": { try ["packs": .array(presetPacks($0["rows"].items))] },
    "eden-preset-song-selection": { try $0.mergeInputs.songSelection($0.url("root")) },
    "eden-preset-prepare": { request in
        let out = try request.get("out").map { URL(fileURLWithPath: try $0.text) }
        return try request.mergeInputs.prepareEden(request.url("root"), out: out)
    },
    "module-ids-bind-movie-actor": { request in
        try bindMovieActor(request.bytes("data"), song: request["song"]).write(to: request.output)
        return [:]
    },
    "module-ids-update-pv": { request in
        let (data, proof) = try updatePV(request.bytes("data"), entry: request["entry"])
        try data.write(to: request.output)
        return proof
    },
    "core-merge-merge-record": { request in
        let fields = try mergeRecord(request["base"].properties, incoming: request["incoming"].properties,
                                     allowed: Set(request["allowed_additions"].strings.map { Data($0.utf8) }),
                                     overrides: request["overrides"])
        return ["record": orderedProperties(fields)]
    },
    "voice-selection-read-pins": { try ["pins": .array(readPins($0["rows"].items))] },
    "voice-selection-approved": { try ["pins": .array(voiceFiles($0["wide"].boolean))] },
    "core-audio-ready": { try ["folder": .string(voicesReady($0.url("root"), wide: $0["wide"].boolean).path)] },
    "core-audio-one": { try ["song": orderedProperties(oneVoiceSong($0.bytes("blob"), pv: $0["pv"].integer))] },
    "core-audio-add-voices": { request in
        let groups = try request["groups"].items.map { group in
            let row = try group.items
            let names: [String]
            if case .string(let name) = row[1] { names = [name] } else { names = try row[1].strings }
            return try VoiceGroup(row[0].integer, names: names, fields: row[2].properties)
        }
        return try request.storeVoices(addVoices(request.bytes("blob"), groups: groups))
    },
    "core-audio-check-rows": { request in
        let dir = try request.url("addedPath")
        let rows = try (0..<request["count"].integer).map { i in
            try (Data(contentsOf: dir.appendingPathComponent("k\(i)")), Data(contentsOf: dir.appendingPathComponent("v\(i)")))
        }
        try checkVoiceRows(request.bytes("result"), before: request.bytes("before"), added: rows)
        return [:]
    },
    "core-audio-voice-selection": { try voiceSelection($0["parent"].text, voices: $0["voices"].text) },
    "core-audio-source-set": { request in
        let (parent, db, added) = try request.mergeInputs.voiceSource(request.url("base"), root: request.url("root"),
                                                                     selected: request["selected"], name: request["name"].text,
                                                                     parentLock: request["parent_lock"].text)
        let result = try request.storeVoices((db, added))
        return try ["parent": parent, "count": result["count"]]
    },
    "core-audio-with-voice-rows": { request in
        try request.storeVoices(withVoiceRows(request.bytes("original"), data: request["data"], wide: request["wide"].boolean))
    },
    "core-audio-verify": { request in
        try request.mergeInputs.verifyVoices(request.url("out"), parent: request["parent"], selected: request["selected"],
                                             db: request.bytes("db"), added: request["added"].integer)
    },
    "core-audio-apply-voices": { request in
        try request.mergeInputs.applyVoices(request.url("out"), root: request.url("root"), parent: request["parent"],
                                            selected: request["selected"], db: request.bytes("db"), added: request["added"].integer)
    },
    "mac-product-prepare": { request in
        let product = try request.macProduct
        if let stage = request.get("out") {
            try product.publish(URL(fileURLWithPath: stage.text), rules: request["rules"], doc: request["doc"])
            return [:]
        }
        return try product.prepare(request.url("live"))
    },
    "mac-product-expected": { try ["manifest": .string($0.macProduct.expected())] },
]

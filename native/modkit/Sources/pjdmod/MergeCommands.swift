import Foundation
import PJDModKit

extension JSON {
    var mergeInputs: MergeInputs { get throws { try MergeInputs(self["inputs"]) } }

    var entryPairs: [(String,JSON)] {
        get throws { try items.map { try ($0.items[0].text, $0.items[1]) } }
    }

    var glyphs: [Int:Glyphs] {
        get throws { try Dictionary(uniqueKeysWithValues: pairs.map { (Int($0.0)!, Glyphs(try $0.1.text.unicodeScalars)) }) }
    }

    func fileData(_ key: String) throws -> [String:Data] {
        try urls(key).mapValues { try Data(contentsOf: $0) }
    }
}

private func storeFiles(_ files: [String:Data], _ root: URL) throws -> JSON {
    let names = files.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    for (i, name) in names.enumerated() { try files[name]!.write(to: root.appendingPathComponent(String(i))) }
    return ["files": .strings(names)]
}

let mergeCommands: [String: Operation] = [
    "edan-mods-discover": { request in
        let entries = try request["entries"].entryPairs.map { ($0.0, URL(fileURLWithPath: try $0.1.text)) }
        return try ["pending": .array(discoverPackages(entries))]
    },
    "edan-mods-ready-song": { request in
        try convertReady(request.url("folder"), pid: request["pid"].text, root: request.url("root"),
                         slot: request["slot"].integer, lock: request["lock"].text)
    },
    "edan-mods-plan": { request in
        let occupied = try Set(request["occupied"].items.map { try $0.integer } + request["reserved"].items.map { try $0.integer })
        let result = try songPlan(request["pending"].entryPairs, previous: request["previous"].items, preset: request["preset"].text,
                                  occupied: occupied, artSpace: request["art_space"].integer)
        return ["plan": result.plan, "notices": .strings(result.notices)]
    },
    "edan-mods-prepare": { request in
        try request.mergeInputs.prepare(request.url("scratch"), selection: request["selection"],
                                        pending: request["pending"], media: request.url("media"), movies: request.url("movies"))
    },
    "module-ids-costume-bindings": { request in
        let entries = try request["song"].entryPairs.map { ($0.0, try $0.1.text) }
        return try ["bindings": costumeBindings(entries, source: request["source"].text)]
    },
    "module-assets-lock": { try ["lock": .string(fingerprint($0["doc"]))] },
    "module-assets-assets": { request in
        try storeFiles(moduleAssets(request.url("ready"), current: request.bytes("current"),
                                    expected: request["expected"].text), request.output)
    },
    "module-assets-verify-tables": { request in
        try verifyModuleTables(request.fileData("tablesPath"))
        return [:]
    },
    "check-catalog-check-menu": { request in
        let (matched, count) = try checkMenu(request.bytes("source"), request.bytes("output"),
                                             additions: Set(request["additions"].items.map { try $0.integer }))
        return ["matched": .object(matched.map { (String($0.key), .fields($0.value)) }), "count": .int(count)]
    },
    "check-catalog-check-chart-rows": { request in
        try checkChartRows(request["fields"].fields, request["gm"].fields, request["song"])
        return [:]
    },
    "binding-score-policy": { try ["policy": .string(scorePolicy($0["active"], deployed: $0["deployed"].boolean))] },
    "binding-song-identity": { try ["identity": SongIdentity($0["row"]).array] },
    "binding-deployment-catalog": { request in
        let result = try request.mergeInputs.readDeployment(request.url("mod"), manifest: request["manifest"].text)
        return ["rows": result.0, "songs": .array(result.1.map(\.array)), "policy": .string(result.2)]
    },
    "chart-access-extra-masks": { try ["masks": extraMasks($0["rows"].items)] },
    "fixed-validate-base": { request in
        try request.mergeInputs.validateBase()
        return [:]
    },
    "fixed-validate-output": { request in
        try validateOutput(request.url("root"), expected: request.get("expected")?.text, profile: request.mergeInputs.profile)
    },
    "mac-product-localized": { request in
        let parent = try request.get("expanded").map { try digest(URL(fileURLWithPath: $0.text).appendingPathComponent("manifest.json").path) }
        let result = try localized(request["variant"].text, source: request["source"], active: request["active"],
                                    parent: parent ?? request["parent"].text, font: [:])
        return ["rules": result.rules, "doc": result.doc]
    },
    "cn-art-apply": { request in
        let files = try request.mergeInputs.applySprites(request.url("mod"), wide: request["wide"].boolean,
                                                         fromJP: request["from_jp"].boolean)
        return ["files": .strings(files)]
    },
    "cn-font-tables": { request in
        let groups = try fontTables(request.bytes("data"))
        return ["tables": .object(groups.map { (String($0.key), .string(String(String.UnicodeScalarView($0.value.sorted())))) })]
    },
    "cn-font-coverage": { try fontCoverage($0["text"].glyphs, tables: $0["tables"].glyphs) },
    "cn-font-files": { request in
        try storeFiles(request.mergeInputs.chineseFont().plan(request.url("mod")).files(), request.output)
    },
    "cn-font-apply": { request in
        let mod = try request.url("mod")
        return try ["files": .strings(applyFont(request.mergeInputs.chineseFont().plan(mod).files(), to: mod))]
    },
    "cn-font-plan": { request in
        let plan = try request.mergeInputs.chineseFont().plan(request.url("mod"))
        try plan.raw?.write(to: request.output)
        return ["cells": .array(plan.cells.map { .array($0.map(JSON.int)) }), "extra": .strings(plan.extra)]
    },
]

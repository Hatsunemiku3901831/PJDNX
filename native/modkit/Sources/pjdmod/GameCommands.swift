import Foundation
import PJDModKit

let gameCommands: [String: Operation] = [
    "game-boot": { request in
        let boot = DeviceBoot(DeviceHome(try request.url("home")))
        return ["environment": .fields(boot.environment), "message": boot.message.map(JSON.string) ?? .null,
                "mounted": .strings(boot.mounted), "state": .string(boot.state.rawValue)]
    },
    "game-base": { request in
        let home = DeviceHome(try request.url("home"))
        let stale = !DeviceBase.isCurrent(home, installed: GameContent(home).installed)
        if stale { try DeviceBase.build(home) }
        return ["built": .bool(stale)]
    },
    "game-scan": { request in
        let scan = try request.game.scan(request.sources, keys: request.keysURL)
        return [
            "rows": .array(scan.rows.map {
                ["name": .string($0.name), "state": .string($0.state.rawValue), "bytes": .int($0.bytes),
                 "source": .string($0.source), "note": $0.note?.json ?? .null]
            }),
            "refused": .array(scan.refused.map { ["source": .string($0.source), "note": $0.note.json] }),
            "keys": .string(scan.keys.rawValue), "missingKeys": .strings(scan.missingKeys),
        ]
    },
    "game-import": { request in
        let available = try request["available"].integer
        return try request.game.run(request.sources, keys: request.keysURL, names: request.get("names")?.strings,
                                    consume: request.get("consume")?.boolean ?? false, available: { available }).json
    },
    "game-verify": { try $0.game.verify().json },
    "game-remove": { request in
        try request.game.remove(request["names"].strings)
        return [:]
    },
]

private extension JSON {
    var game: GameImport { get throws { try GameImport(DeviceHome(url("home"))) } }
    var sources: [URL] { get throws { try self["sources"].strings.map { URL(fileURLWithPath: $0) } } }
    var keysURL: URL? { get throws { try get("keys").map { try URL(fileURLWithPath: $0.text) } } }
}

private extension GameNote {
    var json: JSON { .strings([what, fix, kept]) }
}

private extension Array where Element == GameResult {
    var json: JSON {
        ["results": .array(map { ["name": .string($0.name), "ok": .bool($0.ok), "note": $0.note?.json ?? .null] })]
    }
}

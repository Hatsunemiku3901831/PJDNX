import Foundation
import PJDModKit

extension JSON {
    func url(_ key: String) throws -> URL { try URL(fileURLWithPath: self[key].text) }
    func bytes(_ key: String) throws -> Data { try Data(contentsOf: url(key + "Path")) }

    func parts(_ key: String) throws -> [Data] {
        try self[key + "Path"].items.map { try Data(contentsOf: URL(fileURLWithPath: $0.text)) }
    }

    var dlcURLs: [URL] {
        get throws { try self["dlc"].items.map { try URL(fileURLWithPath: $0.text) } }
    }

    var pvID: Int {
        get throws {
            switch self {
            case .int(let id): return id
            case .bool(let b): throw ModKitError("invalid PV id \(b ? "True" : "False")")
            case .string(let s): throw ModKitError("invalid PV id \(repr(s))")
            case .null: throw ModKitError("invalid PV id None")
            default: throw ModKitError("invalid PV id \(String(decoding: try canonical(), as: UTF8.self))")
            }
        }
    }
}

let catalogCommands: [String: Operation] = [
    "catalog-parse": { request in
        let only: Int?
        if case .null = try request["only"] { only = nil } else { only = try request["only"].integer }
        let parsed = try parsePV(request.bytes("data"), request["source"].text, only: only)
        let endings = Data(parsed.rows.map(\.eol).joined(separator: [0]))
        try endings.write(to: request.url("eolPath"))
        return ["lines": .array(parsed.rows.map { row in
            .array([.int(row.number), .string(row.key), .string(row.value), .int(row.line)])
        })]
    },
    "catalog-disabled-script": { try ["value": .bool(disabledScript($0["song"].fields, $0["key"].text))] },
    "catalog-alternate-files": { try ["files": .array(alternateFiles($0["song"].fields).map(JSON.string))] },
    "catalog-validate": { request in
        try validateSong(request["song"].fields, request["where"].text)
        return [:]
    },
    "catalog-extract-song": { request in
        let mapping = try request["bindings"].pairs.map { ($0.0, try $0.1["costume"].integer) }
        let (data, refs) = try extractSong(request.bytes("data"), request["original_id"].pvID,
                                          request["runtime_id"].pvID, source: request["source"].text,
                                          bindings: Dictionary(uniqueKeysWithValues: mapping))
        try data.write(to: request.output)
        return ["refs": .object(refs.map { ($0.key, .string($0.value)) })]
    },
    "catalog-reserved-ids": { request in
        let ids = try reservedIDs(request.url("romfs"), request.dlcURLs, display: request["display"].text)
        return ["ids": .array(ids.sorted().map(JSON.int))]
    },
    "catalog-extend": { request in
        try extendPV(request.bytes("base"), request.parts("additions")).write(to: request.output)
        return [:]
    },
    "catalog-merge-catalog": { request in
        let files = try mergeCatalog(request.url("romfs"), request.dlcURLs, display: request["display"].text,
                                     db: request.parts("db_parts"), fields: request.parts("field_parts"),
                                     includeList: request["include_list"].boolean)
        for (name, data) in files {
            let url = try request.output.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return ["files": .array([databasePath, fieldPath, listPath].filter { files[$0] != nil }.map(JSON.string))]
    },
    "pvlist-unpack-list": { request in
        try unpackList(request.bytes("data")).write(to: request.output)
        return [:]
    },
    "pvlist-pack": { request in
        try packList(request.bytes("raw")).write(to: request.output)
        return [:]
    },
    "pvlist-list-ids": { try ["ids": .array(listIDs($0.bytes("raw")).sorted().map(JSON.int))] },
    "pvlist-append-list": { request in
        let songs = try request["songs"].pairs.map { (Int($0.0)!, try $0.1.fields) }
        try appendList(request.bytes("data"), Dictionary(uniqueKeysWithValues: songs)).write(to: request.output)
        return [:]
    },
]

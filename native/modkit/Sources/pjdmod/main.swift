import Foundation
import PJDModKit
import zlib

typealias Operation = (JSON) throws -> JSON

let primitives: [String: Operation] = [
    "version": { _ in ["tables": .string(tablesDigest), "zlib": .string(String(cString: zlibVersion()))] },
    "json-canonical": { request in
        try JSON.read(request["in"].text).save(request["out"].text)
        return [:]
    },
    "fingerprint": { try ["sha256": .string(fingerprint($0["value"]))] },
    "digest": { try ["sha256": .string(digest($0["path"].text))] },
    "inventory": { try ["files": .array(inventory($0["root"].text).map(JSON.string))] },
    "payload-files": { try ["files": payloadFiles($0["root"].text)] },
    "safe-relative": { try ["path": .string(safeRelative($0["path"].text))] },
    "checked-file": { try ["path": .string(checkedFile($0["root"].text, $0["relative"].text))] },
    "farc-pack": { request in
        try farcPack(request["name"].text, request.input).write(to: request.output)
        return [:]
    },
    "farc-unpack": { request in
        let (name, raw) = try farcUnpack(request.input)
        try raw.write(to: request.output)
        return ["name": .string(name)]
    },
    "toml": { try ["value": toml($0.input)] },
]

let operations = Dictionary(uniqueKeysWithValues:
    [primitives, catalogCommands, chartCommands, mediaCommands, artCommands, songCommands, mergeCommands, presetCommands,
     deviceCommands, libraryCommands, overlayCommands, resourceCommands, costumeCommands, gameCommands].flatMap { $0 })

do {
    let name = CommandLine.arguments.dropFirst().first ?? ""
    guard let operation = operations[name] else { throw ModKitError("unknown operation \(name)") }
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let request: JSON = input.isEmpty ? [:] : try JSON.parse(input, name: "stdin")
    try FileHandle.standardOutput.write(operation(request).canonical())
} catch {
    let message = (error as? ModKitError)?.message ?? error.localizedDescription
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

extension JSON {
    var input: Data {
        get throws { try Data(contentsOf: URL(fileURLWithPath: self["in"].text)) }
    }

    var output: URL {
        get throws { try URL(fileURLWithPath: self["out"].text) }
    }
}

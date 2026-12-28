import Foundation
import PJDModKit
import zlib

typealias Operation = (JSON) throws -> JSON

let primitives: [String: Operation] = [
    "version": { _ in
        ["tables": .string(tablesDigest), "kit": .string(baseKit), "zlib": .string(String(cString: zlibVersion()))]
    },
]

let operations = Dictionary(uniqueKeysWithValues:
    [primitives, mergeCommands,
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
    var output: URL {
        get throws { try URL(fileURLWithPath: self["out"].text) }
    }
}

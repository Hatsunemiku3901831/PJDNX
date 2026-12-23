import Foundation
import PJDModKit

let overlayCommands: [String: Operation] = [
    "device-costume-layer": { try makeOverlay($0, costumeLayer) },
    "device-resource-layer": { try makeOverlay($0, resourceLayer) },
]

private func makeOverlay(_ request: JSON, _ build: ([URL], URL, String) throws -> String) throws -> JSON {
    let folders = try request["parts"].strings.map { URL(fileURLWithPath: $0) }
    let base = try digest(request.url("mod").appendingPathComponent("manifest.json").path)
    return try ["sha256": .string(build(folders, request.output, base))]
}

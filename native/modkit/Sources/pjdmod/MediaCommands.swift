import Foundation
import PJDModKit

private extension JSON {
    var endTicks: Int {
        get throws {
            guard case .int(let n) = try self["end_ticks"] else { throw ModKitError("invalid chart end") }
            return n
        }
    }

    var duration: MediaDuration {
        get throws {
            let parts = try self["ogg_duration"].text.split(separator: "/")
            guard (1...2).contains(parts.count), let n = Int(parts[0]),
                  let d = parts.count == 1 ? 1 : Int(parts[1]), d > 0 else {
                throw ModKitError("invalid OGG duration")
            }
            return MediaDuration(n, d)
        }
    }
}

let mediaCommands: [String: Operation] = [
    "media-audio": { try ["duration": .string(audioDuration(Data(contentsOf: $0.url("ogg"))).description)] },
    "media-frames": { try ["frames": .int(frameCount($0.duration, $0.endTicks))] },
    "media-verify": { try verifyMedia($0.url("movie"), $0.url("ogg"), $0.endTicks) },
]

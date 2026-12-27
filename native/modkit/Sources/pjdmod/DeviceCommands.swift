import Foundation
import PJDModKit

let deviceCommands: [String: Operation] = [
    "device-inspect": { request in
        try ["files": .array(request["files"].strings.map { try inspectFormat(URL(fileURLWithPath: $0)) })]
    },
    "device-chart": { request in
        try backgroundChart(Data(contentsOf: request.url("source")), movie: request["movie"].boolean)
            .write(to: request.output)
        return [:]
    },
    "device-allocate": { request in
        try DeviceBase(request.url("base")).allocate(ledger: request["ledger"].items, songs: request["songs"].items)
    },
    "device-movie": { try deviceMovie($0.url("source"), to: $0.output) },
]

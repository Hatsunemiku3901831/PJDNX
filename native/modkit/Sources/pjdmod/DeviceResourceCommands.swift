import Foundation
import PJDModKit

let resourceCommands: [String: Operation] = [
    "device-resources": { request in
        try convertResources(base: request.url("base"), folder: request.url("folder"), out: request.output,
                             taken: request["taken"], costumes: request["costumes"].boolean)
    },
]

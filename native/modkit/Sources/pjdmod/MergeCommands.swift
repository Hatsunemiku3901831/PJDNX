import Foundation
import PJDModKit

let mergeCommands: [String: Operation] = [
    "binding-score-policy": { try ["policy": .string(scorePolicy($0["active"], deployed: $0["deployed"].boolean))] },
]

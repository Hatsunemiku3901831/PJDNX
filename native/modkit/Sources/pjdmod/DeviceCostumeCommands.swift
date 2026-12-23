import Foundation
import PJDModKit

let costumeCommands: [String: Operation] = [
    "device-costumes": { request in
        try convertCostumes(base: request.url("base"), folder: request.url("folder"), out: request.output,
                            ledger: request["ledger"], live: request["live"].strings, taken: request["taken"],
                            others: request["others"])
    },
]

import Foundation
import PJDModKit

private extension JSON {
    var library: DeviceLibrary {
        get throws { try DeviceLibrary(mods: url("mods"), base: url("base"), mod: url("mod")) }
    }
}

let libraryCommands: [String: Operation] = [
    "device-import": { request in
        try request.library.importSource(request.url("source"), available: request["available"].integer,
                                         media: request.url("media"), imported: request["imported"].text,
                                         movies: request.get("movies")?.boolean ?? true)
    },
    "device-enable": { request in
        try request.library.setEnabled(request["id"].text, enabled: true)
        return [:]
    },
    "device-disable": { request in
        try request.library.setEnabled(request["id"].text, enabled: false)
        return [:]
    },
    "device-delete": { request in
        try request.library.delete(request["id"].text)
        return [:]
    },
    "device-list": { try $0.library.list() },
    "device-order": { request in
        try request.library.setOrder(request["order"].strings)
        return [:]
    },
    "device-apply": { request in
        try request.library.apply(mounted: request["mounted"].strings, progress: { stage, index, total in
            let line = DeviceText.applyProgress(stage, index, total)
            FileHandle.standardError.write(Data((line + "\n").utf8))
        })
        return [:]
    },
]

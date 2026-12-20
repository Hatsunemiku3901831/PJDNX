import Foundation
import PJDModKit

typealias Object = [String: Any]
typealias Operation = (Object) throws -> Object

let operations: [String: Operation] = [
    "version": { _ in version() },
]

do {
    let name = CommandLine.arguments.dropFirst().first ?? ""
    guard let operation = operations[name] else { throw ModKitError("unknown operation \(name)") }
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let request = input.isEmpty ? [:] : try JSONSerialization.jsonObject(with: input) as! Object
    let response = try operation(request)
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: response))
} catch {
    let message = (error as? ModKitError)?.message ?? error.localizedDescription
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

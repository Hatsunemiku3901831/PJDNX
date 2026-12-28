public struct KeyMap {
    public typealias Bindings = [String: [String]]
    public private(set) var bindings: Bindings
    private let defaults: Bindings

    public init(_ keys: Bindings?, defaults: Bindings) {
        self.defaults = defaults
        bindings = keys ?? defaults
    }

    public func owner(of key: String) -> String? {
        bindings.first { $0.value.contains(key) }?.key
    }

    public mutating func assign(_ key: String, to function: String?) {
        if let owner = owner(of: key) {
            if owner == function { return }
            bindings[owner]?.removeAll { $0 == key }
            if bindings[owner] == [] { bindings[owner] = nil }
        }
        if let function { bindings[function, default: []].append(key) }
    }

    public mutating func reset() {
        bindings = defaults
    }

    public var custom: Bindings? {
        bindings.mapValues(Set.init) == defaults.mapValues(Set.init) ? nil : bindings
    }
}

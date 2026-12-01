import Foundation

/// Small LRU keyed by (text, target, style). Engine output for a web page is reused across reloads.
public final class TranslationCache: @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var storage: [String: String] = [:]
    private var order: [String] = []

    public init(capacity: Int = 2000) {
        self.capacity = capacity
    }

    public static func key(text: String, target: Language, style: TranslationStyle) -> String {
        "\(target.rawValue)|\(style.rawValue)|\(text)"
    }

    public func value(for key: String) -> String? {
        lock.withLock {
            guard let value = storage[key] else { return nil }
            touch(key)
            return value
        }
    }

    public func insert(_ value: String, for key: String) {
        lock.withLock {
            storage[key] = value
            touch(key)
            while order.count > capacity { storage[order.removeFirst()] = nil }
        }
    }

    public var count: Int { lock.withLock { storage.count } }

    private func touch(_ key: String) {
        if let index = order.lastIndex(of: key) { order.remove(at: index) }
        order.append(key)
    }
}

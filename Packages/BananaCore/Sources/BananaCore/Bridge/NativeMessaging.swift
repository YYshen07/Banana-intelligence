import Foundation

/// Chrome Native Messaging framing: 4-byte native-endian length + UTF-8 JSON.
public enum NativeMessaging {
    /// Chrome rejects host -> browser messages above 1 MB.
    public static let maxOutgoing = 1024 * 1024
    public static let maxIncoming = 64 * 1024 * 1024

    public static func frame(_ payload: Data) -> Data {
        var length = UInt32(payload.count)
        var data = Data(bytes: &length, count: 4)
        data.append(payload)
        return data
    }

    /// Incremental decoder: feed bytes, get complete messages.
    public struct Decoder: Sendable {
        private var buffer = Data()
        public init() {}

        public mutating func feed(_ data: Data) throws -> [Data] {
            buffer.append(data)
            var messages: [Data] = []
            while buffer.count >= 4 {
                let length = buffer.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                guard length <= NativeMessaging.maxIncoming else { throw TranslationError.malformedResponse }
                let total = 4 + Int(length)
                guard buffer.count >= total else { break }
                messages.append(buffer.subdata(in: buffer.startIndex + 4..<buffer.startIndex + total))
                buffer.removeSubrange(buffer.startIndex..<buffer.startIndex + total)
            }
            return messages
        }
    }
}

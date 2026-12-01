import BananaCore
import BananaMLX
import Foundation

/// Chrome Native Messaging mode: the same binary, started by Chrome, speaking length-prefixed JSON on stdio.
enum NativeHost {
    nonisolated static func run() -> Never {
        let relay = BridgeRelay()
        let output = OutputWriter()
        let reader = Thread {
            var decoder = NativeMessaging.Decoder()
            let input = FileHandle.standardInput
            while true {
                let chunk = input.availableData
                // EOF: Chrome closed the port or quit.
                if chunk.isEmpty { exit(0) }
                guard let messages = try? decoder.feed(chunk) else { exit(1) }
                for message in messages {
                    Task {
                        let response = await relay.handle(message)
                        output.write(response)
                    }
                }
            }
        }
        reader.stackSize = 1 << 20
        reader.start()
        dispatchMain()
    }

    /// Serializes frames so concurrent responses never interleave on stdout.
    nonisolated final class OutputWriter: @unchecked Sendable {
        private let lock = NSLock()

        func write(_ payload: Data) {
            var payload = payload
            if payload.count > NativeMessaging.maxOutgoing {
                payload = Data(#"{"id":0,"ok":false,"error":{"code":"too_large","message":"Response too large"}}"#.utf8)
            }
            lock.withLock {
                FileHandle.standardOutput.write(NativeMessaging.frame(payload))
            }
        }
    }
}

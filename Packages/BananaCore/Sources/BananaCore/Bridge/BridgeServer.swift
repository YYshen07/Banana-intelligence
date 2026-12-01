import Foundation
import Network

/// Where the running app listens for extension requests. Published in the App Group container.
public struct BridgeEndpoint: Codable, Equatable, Sendable {
    public var port: UInt16
    public var token: String

    public init(port: UInt16, token: String) {
        self.port = port
        self.token = token
    }

    public static func defaultFileURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SettingsStore.appGroup)?
            .appendingPathComponent("bridge.json")
    }

    public static func read(from url: URL? = defaultFileURL()) -> BridgeEndpoint? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BridgeEndpoint.self, from: data)
    }

    public func write(to url: URL? = defaultFileURL()) throws {
        guard let url else { throw BridgeTransportError.noContainer }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func remove(at url: URL? = defaultFileURL()) {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}

public enum BridgeTransportError: Error, Equatable {
    case noContainer
    case notRunning
    case badResponse(Int)
    case timeout
}

/// Loopback-only HTTP endpoint inside the app. The Safari appex (sandboxed) and the Chrome native
/// host forward extension messages here so one process owns the model and the API key.
public final class BridgeServer: @unchecked Sendable {
    public static let maxBody = 4 * 1024 * 1024

    private let handler: @Sendable (Data) async -> Data
    private let queue = DispatchQueue(label: "banana.bridge.server")
    private var listener: NWListener?
    private let token: String

    public init(handler: @escaping @Sendable (Data) async -> Data) {
        self.handler = handler
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        token = bytes.map { String(format: "%02x", $0) }.joined()
    }

    public func start() async throws -> BridgeEndpoint {
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = SecretBox()
            listener.stateUpdateHandler = { state in
                guard resumed.value.isEmpty else { return }
                switch state {
                case .ready:
                    resumed.value = "done"
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error), .waiting(let error):
                    resumed.value = "done"
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return BridgeEndpoint(port: port, token: token)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch HTTPRequest.parse(buffer) {
            case .complete(let request):
                self.respond(to: request, on: connection)
            case .invalid:
                self.send(status: 400, body: Data(), on: connection)
            case .incomplete:
                if isComplete || error != nil || buffer.count > Self.maxBody + 16_384 {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) {
        guard request.method == "POST", request.path == "/bridge" else {
            return send(status: 404, body: Data(), on: connection)
        }
        guard request.headers["authorization"] == "Bearer \(token)" else {
            return send(status: 401, body: Data(), on: connection)
        }
        let handler = handler
        Task {
            let body = await handler(request.body)
            self.send(status: 200, body: body, on: connection)
        }
    }

    private func send(status: Int, body: Data, on connection: NWConnection) {
        var head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\n"
        head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// Minimal HTTP/1.1 request parser: request line, headers, Content-Length body.
struct HTTPRequest: Equatable {
    enum ParseResult: Equatable {
        case incomplete
        case invalid
        case complete(HTTPRequest)
    }

    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    static func parse(_ data: Data) -> ParseResult {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > 16_384 ? .invalid : .incomplete
        }
        guard let head = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= BridgeServer.maxBody else { return .invalid }
        let available = data.distance(from: headerEnd.upperBound, to: data.endIndex)
        guard available >= length else { return .incomplete }
        let body = data.subdata(in: headerEnd.upperBound..<data.index(headerEnd.upperBound, offsetBy: length))
        return .complete(HTTPRequest(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: body))
    }
}

/// Client side of the loopback bridge (raw TCP, so it also works inside the sandboxed appex).
public enum BridgeClient {
    public static func send(
        _ body: Data, to endpoint: BridgeEndpoint, timeout: Duration = .seconds(180)
    ) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { try await exchange(body, endpoint: endpoint) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw BridgeTransportError.timeout
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private static func exchange(_ body: Data, endpoint: BridgeEndpoint) async throws -> Data {
        guard let port = NWEndpoint.Port(rawValue: endpoint.port) else { throw BridgeTransportError.notRunning }
        let connection = NWConnection(host: .ipv4(.loopback), port: port, using: .tcp)
        let queue = DispatchQueue(label: "banana.bridge.client")
        defer { connection.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                let finished = SecretBox()
                @Sendable func finish(_ result: Result<Data, Error>) {
                    guard finished.value.isEmpty else { return }
                    finished.value = "done"
                    continuation.resume(with: result)
                }
                @Sendable func read(_ buffer: Data) {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
                        var buffer = buffer
                        if let data { buffer.append(data) }
                        if isComplete || error != nil {
                            finish(Result { try parseResponse(buffer) })
                        } else {
                            read(buffer)
                        }
                    }
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        var head = "POST /bridge HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(endpoint.token)\r\n"
                        head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { error in
                            if error != nil { finish(.failure(BridgeTransportError.notRunning)) } else { read(Data()) }
                        })
                    case .failed, .waiting, .cancelled:
                        finish(.failure(BridgeTransportError.notRunning))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    static func parseResponse(_ data: Data) throws -> Data {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)),
            let head = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8),
            let status = head.split(separator: " ").dropFirst().first.flatMap({ Int($0) })
        else { throw BridgeTransportError.notRunning }
        guard status == 200 else { throw BridgeTransportError.badResponse(status) }
        return data.subdata(in: headerEnd.upperBound..<data.endIndex)
    }
}

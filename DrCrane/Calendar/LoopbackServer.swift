import Foundation
import Network

/// Tiny one-shot HTTP listener on 127.0.0.1 that receives Google's OAuth redirect.
final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "drcrane.oauth-loopback")
    private let lock = NSLock()
    private var finished = false
    private var result: Result<[String: String], Error>?
    private var waiter: CheckedContinuation<[String: String], Error>?

    private static let successPage = """
    <!doctype html><meta charset="utf-8"><title>Dr. Crane</title>
    <body style="font-family:-apple-system,sans-serif;text-align:center;padding:80px;color:#222">
    <h2>You're connected.</h2><p>You can close this tab and go back to Dr. Crane.</p></body>
    """

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port Google should redirect to.
    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let port = self?.listener.port?.rawValue { once.resume(.success(port)) }
                case .failed(let error):
                    once.resume(.failure(error))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            self?.deliver(.failure(GoogleAuthError.timedOut))
        }
        return port
    }

    func waitForCallback() async throws -> [String: String] {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(with: result)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }

    func stop() {
        listener.cancel()
    }

    private func deliver(_ outcome: Result<[String: String], Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        result = outcome
        let pending = waiter
        waiter = nil
        lock.unlock()
        pending?.resume(with: outcome)
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let requestLine = request.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2,
                  let components = URLComponents(string: "http://127.0.0.1" + String(parts[1])) else {
                connection.cancel()
                return
            }
            let params = (components.queryItems ?? []).reduce(into: [String: String]()) {
                $0[$1.name] = $1.value ?? ""
            }
            let isCallback = params["code"] != nil || params["error"] != nil
            Self.respond(on: connection, status: isCallback ? "200 OK" : "404 Not Found",
                         body: isCallback ? Self.successPage : "")
            if isCallback { self.deliver(.success(params)) }
        }
    }

    private static func respond(on connection: NWConnection, status: String, body: String) {
        let payload = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// Resumes a continuation at most once (listener state callbacks can fire repeatedly).
    private final class Once<T: Sendable>: @unchecked Sendable {
        private var continuation: CheckedContinuation<T, Error>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
        func resume(_ result: Result<T, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(with: result)
        }
    }
}

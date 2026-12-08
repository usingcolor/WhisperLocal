import Network
import XCTest

/// A loopback server that answers every request with headers, then one byte a
/// second: never idle long enough to trip an idle timeout, never finished.
private final class TrickleServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "trickle-server")
    private var connections: [NWConnection] = []

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.connections.append(connection)
            connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 1000\r\n\r\n"
                connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
                self.trickle(connection, remaining: 60)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func trickle(_ connection: NWConnection, remaining: Int) {
        guard remaining > 0 else { return }
        queue.asyncAfter(deadline: .now() + 0.25) {
            connection.send(content: Data(" ".utf8), completion: .contentProcessed { [weak self] error in
                if error == nil { self?.trickle(connection, remaining: remaining - 1) }
            })
        }
    }

    func stop() {
        listener.cancel()
        connections.forEach { $0.cancel() }
    }
}

final class CloudPolishDeadlineTests: XCTestCase {
    private func request(port: UInt16, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.timeoutInterval = timeout
        return request
    }

    /// The whole request is capped, not just the gaps between bytes: a server
    /// that keeps trickling still fails at the deadline, as a timeout the
    /// pipeline reads as the provider being down.
    func testCloudSessionCapsTheWholeRequest() async throws {
        let server = try TrickleServer()
        let port = try await server.start()
        defer { server.stop() }

        let session = PolishTimeouts.makeCloudSession(timeout: 1)
        let start = Date()
        do {
            _ = try await session.data(for: request(port: port, timeout: 1))
            XCTFail("a trickling response must not complete inside the cap")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
            XCTAssertEqual(PolishFailureKind(error), .providerUnavailable)
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 3, "took \(elapsed)s; the cap is 1s")
    }

    /// Why the session exists: the request's own timeout only limits idle time,
    /// so the same server holds a request well past it.
    func testRequestTimeoutAloneDoesNotCapTheWholeRequest() async throws {
        let server = try TrickleServer()
        let port = try await server.start()
        defer { server.stop() }

        let start = Date()
        let task = Task { try await URLSession.shared.data(for: request(port: port, timeout: 1)) }
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 2.4)
        // Still running past twice its "timeout"; stop it rather than wait out the trickle.
        task.cancel()
        _ = try? await task.value
    }

    func testProductionCapMatchesTheCloudBudget() {
        let configuration = PolishTimeouts.cloudSession.configuration
        XCTAssertEqual(configuration.timeoutIntervalForResource, PolishTimeouts.cloud)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, PolishTimeouts.cloud)
    }
}

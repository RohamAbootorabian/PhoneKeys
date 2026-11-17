import Foundation
import Network
import Testing
@testable import PhoneKeysShared

/// Real loopback connections: a TLS-PSK listener and clients with right/wrong/no key.
@Suite(.serialized) struct SecureTransportTests {
    private static func key(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }

    /// Starts a listener on a random port; returns it, its port, and a stream of received bytes.
    private func startServer(psk: Data) async throws -> (NWListener, UInt16, AsyncStream<Data>) {
        let listener = try NWListener(using: SecureTransport.parameters(psk: psk), on: .any)
        let (stream, cont) = AsyncStream<Data>.makeStream()
        listener.newConnectionHandler = { conn in
            conn.start(queue: .global())
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                if let data { cont.yield(data) }
            }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { c in
            nonisolated(unsafe) var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready: resumed = true; c.resume(returning: listener.port!.rawValue)
                case let .failed(e): resumed = true; c.resume(throwing: e)
                default: break
                }
            }
            listener.start(queue: .global())
        }
        return (listener, port, stream)
    }

    /// Connects and reports whether the connection became ready within the timeout.
    private func connect(port: UInt16, params: NWParameters, send: Data? = nil) async -> Bool {
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: params)
        let ready: Bool = await withCheckedContinuation { c in
            nonisolated(unsafe) var resumed = false
            let finish: @Sendable (Bool) -> Void = { ok in
                guard !resumed else { return }
                resumed = true
                c.resume(returning: ok)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(false) }
        }
        if ready, let send {
            conn.send(content: send, completion: .idempotent)
            try? await Task.sleep(for: .milliseconds(300))
        }
        conn.cancel()
        return ready
    }

    private func firstData(_ stream: AsyncStream<Data>, timeout: Duration = .seconds(2)) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask { for await d in stream { return d }; return nil }
            group.addTask { try? await Task.sleep(for: timeout); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    @Test func sameKeyConnectsAndDeliversData() async throws {
        let (listener, port, received) = try await startServer(psk: Self.key(1))
        defer { listener.cancel() }

        let payload = try LineFraming.encode(.edit(delete: 0, insert: "سلام 👋"))
        let ok = await connect(port: port, params: SecureTransport.parameters(psk: Self.key(1)), send: payload)
        #expect(ok)
        #expect(await firstData(received) == payload)
    }

    @Test func wrongKeyIsRejected() async throws {
        let (listener, port, received) = try await startServer(psk: Self.key(1))
        defer { listener.cancel() }

        let ok = await connect(port: port, params: SecureTransport.parameters(psk: Self.key(2)),
                               send: Data("{\"type\":\"ping\"}\n".utf8))
        #expect(!ok)
        #expect(await firstData(received, timeout: .milliseconds(500)) == nil)
    }

    @Test func plaintextClientCannotSendMessages() async throws {
        let (listener, port, received) = try await startServer(psk: Self.key(1))
        defer { listener.cancel() }

        // Plain TCP connects at the socket level, but its bytes are not valid TLS,
        // so the server never delivers them to the app.
        _ = await connect(port: port, params: .tcp,
                          send: Data("{\"type\":\"edit\",\"delete\":0,\"insert\":\"pwned\"}\n".utf8))
        #expect(await firstData(received, timeout: .milliseconds(500)) == nil)
    }
}

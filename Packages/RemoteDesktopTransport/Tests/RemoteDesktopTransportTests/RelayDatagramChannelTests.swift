// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation
import RemoteDesktopCore
@testable import RemoteDesktopTransport
import Synchronization
import Testing

/// A loopback UDP socket that echoes every datagram back to its sender,
/// standing in for the embedded node's relay loopback port.
private final class UDPEchoServer: Sendable {
    let port: UInt16
    private let descriptor: Int32
    private let source: any DispatchSourceRead

    init() throws {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { throw TransportError.other(detail: "socket failed") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            Darwin.close(descriptor)
            throw TransportError.other(detail: "bind failed")
        }
        var named = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &named) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        self.descriptor = descriptor
        port = UInt16(bigEndian: named.sin_port)
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 65_536)
            var sender = sockaddr_storage()
            var senderLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let count = withUnsafeMutablePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(descriptor, &buffer, buffer.count, 0, $0, &senderLength)
                }
            }
            guard count > 0 else { return }
            _ = withUnsafePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(descriptor, buffer, count, 0, $0, senderLength)
                }
            }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
    }

    func stop() {
        source.cancel()
    }
}

// The relay starter is a process-wide hook, so these tests restore it
// and do not run beside each other.
@Suite(.serialized) struct RelayDatagramChannelTests {
    @Test func relayChannelEchoesAndStopsRelayOnce() async throws {
        let echo = try UDPEchoServer()
        defer { echo.stop() }
        let stops = Mutex(0)
        let previous = EmbeddedDatagramRelay.starter.withLock { starter -> EmbeddedDatagramRelay.Starter? in
            let previous = starter
            starter = { _, _ in
                (loopbackPort: echo.port, stop: { stops.withLock { $0 += 1 } })
            }
            return previous
        }
        defer { EmbeddedDatagramRelay.starter.withLock { $0 = previous } }

        #expect(EmbeddedDatagramRelay.isAvailable)
        let relay = try await EmbeddedDatagramRelay.start(remoteHost: "mac.example.ts.net", tailnetPort: 54_321)
        let inner = try UDPDatagramChannel.open(
            host: "127.0.0.1",
            options: DatagramOptions(localPort: nil, remotePort: relay.loopbackPort, receiveBufferSize: nil)
        )
        let channel = RelayDatagramChannel(localPort: 54_321, inner: inner, stopRelay: relay.stop)
        #expect(channel.localPort == 54_321)

        let (stream, continuation) = AsyncStream.makeStream(of: Datagram.self)
        channel.start(onReceive: { continuation.yield($0) }, onClose: { _ in continuation.finish() })
        channel.send(Data("ping".utf8))
        var received: Data?
        for await datagram in stream {
            received = datagram.payload
            break
        }
        #expect(received == Data("ping".utf8))

        channel.close()
        channel.close()
        #expect(stops.withLock { $0 } == 1)
    }

    @Test func startWithoutAStarterThrows() async {
        let previous = EmbeddedDatagramRelay.starter.withLock { starter -> EmbeddedDatagramRelay.Starter? in
            let previous = starter
            starter = nil
            return previous
        }
        defer { EmbeddedDatagramRelay.starter.withLock { $0 = previous } }

        #expect(!EmbeddedDatagramRelay.isAvailable)
        await #expect(throws: TransportError.self) {
            _ = try await EmbeddedDatagramRelay.start(remoteHost: "mac.example.ts.net", tailnetPort: 54_321)
        }
    }
}

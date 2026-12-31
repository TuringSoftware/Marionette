// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MarionetteKit

/// Addresses that answer after a while, with a latency of their own, or fail.
private struct ScriptedNetwork: TransportFactory {
    struct Address {
        var delay: Duration = .zero
        var latency: Duration = .milliseconds(40)
        var failure: ConnectionFailure?
    }

    var addresses: [String: Address]

    func reach(_ computer: ComputerConfiguration) async throws(ConnectionFailure) -> ReachedAddress {
        let address = addresses[computer.host]!
        do { try await Task.sleep(for: address.delay) } catch { throw .cancelled }
        if let failure = address.failure { throw failure }
        return ReachedAddress(latency: address.latency)
    }

    func makeTransport(for computer: ComputerConfiguration, prompts: any PromptHandler) async throws(ConnectionFailure) -> PreparedTransport {
        PreparedTransport(provider: SimulatedTransport(peer: computer.endpoint))
    }
}

@Suite struct AddressRaceTests {
    private static let never = ScriptedNetwork.Address(delay: .seconds(60))

    private func race(_ addresses: KeyValuePairs<String, ScriptedNetwork.Address>) -> AddressRace {
        var computer = ComputerConfiguration(host: addresses[0].key)
        computer.otherAddresses = addresses.dropFirst().map { ComputerConfiguration.Address(host: $0.key) }
        return AddressRace(computer.places, transports: ScriptedNetwork(addresses: Dictionary(uniqueKeysWithValues: addresses.map { ($0.key, $0.value) })))
    }

    @Test func anAddressNearbyIsTakenAtOnce() async {
        var race = race(["silent": Self.never, "near": .init(latency: .milliseconds(3)), "slow": Self.never])
        defer { race.stop() }
        let started = ContinuousClock.now
        #expect(await race.next()?.computer.host == "near")
        #expect(ContinuousClock.now - started < AddressRace.patience)
    }

    /// A name can take longer to look up than a VPN's round trip.
    @Test func aQuickerAddressThatAnswersALittleLaterGoesFirst() async {
        var race = race(["vpn": .init(), "name": .init(delay: .milliseconds(30), latency: .milliseconds(3))])
        defer { race.stop() }
        #expect(await race.next()?.computer.host == "name")
        #expect(await race.next()?.computer.host == "vpn")
        #expect(await race.next() == nil)
    }

    @Test func theOnlyAnswerDoesNotWaitForTheRest() async {
        var race = race(["silent": Self.never, "vpn": .init()])
        defer { race.stop() }
        let started = ContinuousClock.now
        #expect(await race.next()?.computer.host == "vpn")
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func anAddressThatAnswersWhileAnotherIsTriedIsNext() async throws {
        var race = race(["silent": Self.never, "late": .init(delay: .milliseconds(250)), "vpn": .init()])
        defer { race.stop() }
        #expect(await race.next()?.computer.host == "vpn")
        #expect(await race.next()?.computer.host == "late")
    }

    /// Once the computer has answered, a silent address does not hold up its answer for long.
    @Test func aSilentAddressIsNotWaitedForAfterAnAnswer() async {
        var race = race(["silent": Self.never, "vpn": .init()])
        defer { race.stop() }
        let started = ContinuousClock.now
        #expect(await race.next()?.computer.host == "vpn")
        #expect(await race.next() == nil)
        #expect(ContinuousClock.now - started < .seconds(15))
        #expect(race.isIncomplete)
    }

    /// The VPN may be up a moment later, while the address at home stays silent.
    @Test func reconnectingDoesNotWaitForASilentAddressOnceAnotherHasFailed() async {
        var computer = ComputerConfiguration(host: "home")
        computer.otherAddresses = [.init(host: "vpn")]
        let network = ScriptedNetwork(addresses: ["home": Self.never, "vpn": .init(failure: .unreachable(host: "vpn", detail: ""))])
        var race = AddressRace(computer.places, isReconnecting: true, transports: network)
        defer { race.stop() }
        let started = ContinuousClock.now
        #expect(await race.next() == nil)
        #expect(ContinuousClock.now - started < .seconds(15))
    }

    @Test func equalAddressesKeepTheirOrder() async {
        var race = race(["a": .init(delay: .milliseconds(20)), "b": .init(), "c": .init(delay: .milliseconds(10))])
        defer { race.stop() }
        var order: [String] = []
        while let next = await race.next() { order.append(next.computer.host) }
        #expect(order == ["a", "b", "c"])
    }

    @Test func thereIsNoneWhenAllFail() async {
        var race = race(["a": .init(failure: .unreachable(host: "a", detail: "")), "b": .init(failure: .localNetworkDenied)])
        defer { race.stop() }
        #expect(await race.next() == nil)
        #expect(race.failures.count == 2)
    }

    @Test func whatIsTheSameAtEveryAddressIsNotTriedAgain() {
        var computer = ComputerConfiguration(host: "studio.local")
        func triesOn(_ failure: ConnectionFailure) -> Bool { ConnectionLadder.mayWorkElsewhere(failure, for: computer) }
        #expect(!triesOn(.modeUnavailable(mode: .highPerformance, reason: .notSupportedByServer)))
        #expect(triesOn(.modeUnavailable(mode: .highPerformance, reason: .mediaBlocked)))
        #expect(triesOn(.timedOut(phase: .negotiating)))
        #expect(!triesOn(.timedOut(phase: .waitingForRemoteUser)), "someone at the Mac was asked")
        computer.tunnel.isEnabled = true
        #expect(triesOn(.tunnelFailed(detail: "")))
        computer.tunnel.host = "gateway.example.com"
        #expect(!triesOn(.tunnelFailed(detail: "")))
    }

    /// An SSH server named by the computer's own address is the computer, wherever it is.
    @Test func theTunnelFollowsTheComputerToItsOtherAddresses() {
        var computer = ComputerConfiguration(host: "studio.local")
        computer.otherAddresses = [.init(host: "vpn.example.com")]
        computer.tunnel.isEnabled = true
        computer.tunnel.host = "Studio.local"
        #expect(computer.places.map(\.tunnelServer.host) == ["studio.local", "vpn.example.com"])
        computer.tunnel.host = "vpn.example.com"
        #expect(computer.places.map(\.tunnelServer.host) == ["studio.local", "vpn.example.com"])
        computer.tunnel.host = "gateway.example.com"
        #expect(computer.places.map(\.tunnelServer.host) == ["gateway.example.com", "gateway.example.com"])
    }

    @Test @MainActor func aRefusalCountsWhenReconnectingOnlyIfEveryAddressAnswered() async throws {
        var refusing = fastScenario()
        refusing.failure = (.reachingHost, .identityUnverifiable(detail: ""))
        let fixture = try Fixture([refusing])
        var computer = fixture.computer
        computer.otherAddresses = [.init(host: "vpn.example.com")]
        let network = ScriptedNetwork(addresses: ["test.local": .init(), "vpn.example.com": .init(failure: .unreachable(host: "vpn.example.com", detail: ""))])
        let ladder = ConnectionLadder(registry: fixture.ladder.registry, transports: network)
        func failure(isReconnecting: Bool) async -> ConnectionFailure? {
            do throws(ConnectionFailure) {
                _ = try await ladder.connect(to: computer, options: SessionOptions(), isReconnecting: isReconnecting, prompts: ScriptedPrompts([])) { _ in }
                return nil
            } catch { return error }
        }
        #expect(await failure(isReconnecting: false) == .identityUnverifiable(detail: ""))
        // The addresses' own failures ride along as the detail, so a person
        // can see why each address did not answer.
        guard case .unreachable(let host, let detail)? = await failure(isReconnecting: true) else {
            Issue.record("expected unreachable"); return
        }
        #expect(host == "Test Mac")
        #expect(detail.contains("vpn.example.com"))
    }

    @Test @MainActor func aSessionGoesOnToTheNextAddress() async throws {
        var refusing = fastScenario()
        refusing.failure = (.reachingHost, .identityUnverifiable(detail: ""))
        var fixture = try Fixture([refusing, fastScenario()])
        fixture.computer.otherAddresses = [.init(host: "vpn.example.com")]
        let model = try await fixture.connectedModel()
        #expect(fixture.backend.attempts == 2)
        #expect(model.computer.endpoints.count == 2, "the computer keeps its addresses")
        model.disconnect()
    }

    @Test @MainActor func aRefusedPasswordIsNotTriedElsewhere() async throws {
        var refusing = fastScenario()
        refusing.failure = (.authenticating, .authenticationFailed(detail: nil))
        var fixture = try Fixture([refusing])
        fixture.computer.otherAddresses = [.init(host: "vpn.example.com")]
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.phase == .failed(.authenticationFailed(detail: nil)) }
        #expect(fixture.backend.attempts == 1)
        model.disconnect()
    }
}

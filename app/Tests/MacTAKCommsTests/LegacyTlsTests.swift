// The crypto floor's app half (ADR 0001 item A2, #316; dev/g1/NOTES.md
// §G1.36). Servers below the floor are fake-cot-server.py and
// fake-enroll-server.py with --tls12-ciphers: TLS 1.2 with one suite. Static
// RSA (AES128-GCM-SHA256) and CBC-SHA1 (ECDHE-RSA-AES128-SHA) are refused
// through every path the app takes to a server (its streaming connection,
// enrollment, the device profile and the shim's HTTPS GET) unless the
// server's legacy TLS compatibility switch is on; ECDHE-GCM needs no switch.
// A server saved before the switch existed loads with it on.

import Foundation
import XCTest
@testable import MacTAKComms

@MainActor
final class LegacyTlsTests: XCTestCase {
    private var pki: TestPKI?
    private var keychain: TemporaryKeychain?
    private static let password = "legacy-pass"
    private static let staticRSA = "AES128-GCM-SHA256"
    private static let cbcSHA1 = "ECDHE-RSA-AES128-SHA"
    private static let ecdheGCM = "ECDHE-RSA-AES128-GCM-SHA256"

    override func setUp() async throws {
        pki = try TestPKI.make(clients: ["a"])
        keychain = try TemporaryKeychain()
    }

    override func tearDown() async throws {
        keychain?.delete()
        pki?.remove()
    }

    // MARK: - the setting

    /// A server saved before the switch has no legacyTls key: it loads with
    /// the switch on, through ServerConnections' own settings, so it keeps
    /// connecting as it did. A new server starts with it off, and the
    /// setting persists either way.
    func testAServerSavedBeforeTheSwitchLoadsWithItOn() throws {
        let store = try XCTUnwrap(keychain).store
        let old = ServerConfig(description: "saved before b2",
                               address: ConnectString(host: "127.0.0.1", port: 8089, proto: .ssl), enabled: false)
        XCTAssertFalse(old.legacyTls, "a new server starts with the switch off")
        let settings = MemorySettings()
        settings.set(try Self.withoutLegacyTls([old]), forKey: "mactak.servers")

        let loaded = ServerConnections(settings: settings, identities: store, me: .testing(settings))
        XCTAssertEqual(loaded.servers.map(\.id), [old.id], "the saved server still loads")
        XCTAssertEqual(loaded.servers.first?.legacyTls, true)

        loaded.setLegacyTls(old.id, false)
        let added = ServerConfig(description: "added after b2",
                                 address: ConnectString(host: "127.0.0.1", port: 8090, proto: .ssl), enabled: false)
        loaded.add(added)
        let reopened = ServerConnections(settings: settings, identities: store, me: .testing(settings))
        XCTAssertEqual(reopened.servers.map(\.legacyTls), [false, false])
    }

    /// What main's ServerConfig wrote: the same JSON without legacyTls.
    private static func withoutLegacyTls(_ servers: [ServerConfig]) throws -> Data {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(servers)) as? [[String: Any]])
        XCTAssertTrue(json.allSatisfy { $0["legacyTls"] != nil }, "b2 writes the key")
        return try JSONSerialization.data(withJSONObject: json.map { $0.filter { $0.key != "legacyTls" } })
    }

    // MARK: - the shim's HTTPS GET

    /// The GET takes the floor: a static-RSA or CBC-SHA1 server is refused
    /// before any request, an ECDHE-GCM one is reached; with the switch on,
    /// the old ones are reached too.
    func testTheHTTPSGetTakesTheFloor() async throws {
        let pki = try XCTUnwrap(pki)
        let ca = try Data(contentsOf: URL(fileURLWithPath: pki.caPEM))
        for suite in [Self.staticRSA, Self.cbcSHA1, Self.ecdheGCM] {
            let port = try freePort()
            let server = try FakeServer.enroll(port: port, pki: pki, user: "alice", password: Self.password,
                                               ["--tls12-ciphers", suite])
            defer { server.stop() }
            try await server.waitFor("listening", within: 10)
            let url = try XCTUnwrap(URL(string: "https://127.0.0.1:\(port)/Marti/api/tls/profile/enrollment?clientUid=x"))
            if suite == Self.ecdheGCM {
                let reply = try await TakHTTPS.get(url, user: "alice", password: Self.password, caPEM: ca, verifyHost: false)
                XCTAssertEqual(reply.status, 204, suite)
                continue
            }
            do {
                _ = try await TakHTTPS.get(url, user: "alice", password: Self.password, caPEM: ca, verifyHost: false)
                XCTFail("\(suite): reached a server below the floor")
            } catch let error as CommoError {
                XCTAssertTrue(error.description.contains("CURLcode 35"), "\(suite): \(error)")   // CURLE_SSL_CONNECT_ERROR
            }
            XCTAssertFalse(server.log.contains(" -> "), "\(suite): a request reached the server:\n\(server.log)")
            let legacy = try await TakHTTPS.get(url, user: "alice", password: Self.password, caPEM: ca,
                                                verifyHost: false, legacyTls: true)
            XCTAssertEqual(legacy.status, 204, "\(suite) with the switch on")
        }
    }

    // MARK: - enrollment and the device profile

    /// Enrolling with a static-RSA server fails at its first request; with
    /// the server's switch on, it enrolls and fetches the device profile.
    func testEnrollmentReachesAnOldServerOnlyWithTheSwitch() async throws {
        let pki = try XCTUnwrap(pki), store = try XCTUnwrap(keychain).store
        let profile = try EnrollmentTests.profile(callsign: "LEGACY-1")
        defer { try? FileManager.default.removeItem(at: profile) }
        let port = try freePort()
        let server = try FakeServer.enroll(port: port, pki: pki, user: "alice", password: Self.password,
                                           ["--profile", profile.path, "--tls12-ciphers", Self.staticRSA])
        defer { server.stop() }
        let trust = try store.importTruststore(pkcs12: try pki.truststore().pkcs12, password: TestPKI.password)
        var config = ServerConfig(description: "old", address: ConnectString(host: "127.0.0.1", port: 8089, proto: .ssl),
                                  enrollForCertificate: true, truststore: trust)

        let commo = try CommoClient(uid: "g3-legacy-enroll", callsign: "LEGACY")
        do {
            _ = try await store.enroll(config, user: "alice", password: Self.password, using: commo, port: port)
            XCTFail("enrolled with a server below the floor")
        } catch let error as EnrollmentError {
            XCTAssertEqual(error.step, "the certificate config request")
            XCTAssertEqual(error.status, "other TLS error")
        }
        XCTAssertFalse(server.log.contains(" -> "), "a request reached the server:\n\(server.log)")

        config.legacyTls = true
        let result = try await store.enroll(config, user: "alice", password: Self.password, using: commo, port: port)
        await commo.shutdown()
        XCTAssertNotNil(result.server.identity)
        XCTAssertTrue(result.server.legacyTls, "the enrolled server keeps its switch")
        XCTAssertEqual(result.profile?.callsign, "LEGACY-1", "the device profile came over the legacy GET")
        XCTAssertTrue(server.log.contains("profile for clientUid=g3-legacy-enroll"), server.log)
    }

    // MARK: - the streaming connection

    /// A server whose port only speaks static RSA: its handshake fails with
    /// the switch off and the server never connects; turned on, it
    /// connects, and the setting persists.
    func testTheStreamingConnectionFollowsTheServersSwitch() async throws {
        let pki = try XCTUnwrap(pki), store = try XCTUnwrap(keychain).store
        let port = try freePort()
        let server = try FakeServer.cot(port: port, ["--tls", pki.serverCert, pki.serverKey, "--client-ca", pki.caPEM,
                                                     "--tls12-ciphers", Self.staticRSA])
        defer { server.stop() }
        let package = FileManager.default.temporaryDirectory.appendingPathComponent("mactak-\(UUID().uuidString.prefix(8)).zip")
        try IdentityStoreTests.package(pki: pki, client: "a", port: port, callsign: "LEGACY-2").write(to: package)
        defer { try? FileManager.default.removeItem(at: package) }

        let settings = MemorySettings()
        let connections = ServerConnections(settings: settings, identities: store, me: .testing(settings))
        try connections.start()
        let id = try XCTUnwrap(try connections.importPackage(at: package).first?.id)
        XCTAssertEqual(connections.servers.first?.legacyTls, false, "an imported server starts with the switch off")
        try await server.waitFor("tls handshake failed", within: 15)
        XCTAssertNotEqual(connections.status[id], .connected)
        XCTAssertFalse(server.log.contains("tls client CN=a"), server.log)

        connections.setLegacyTls(id, true)
        try await waitFor("connected") { connections.status[id] == .connected }
        try await server.waitFor("tls client CN=a", within: 5)
        await connections.stop()
        let reopened = ServerConnections(settings: settings, identities: store, me: .testing(settings))
        XCTAssertEqual(reopened.servers.first?.legacyTls, true)
    }
}

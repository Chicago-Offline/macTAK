// ServerConfig.swift — one TAK server connection, as the app keeps it (G3.2b).
//
// What a data package's cot_streams entry becomes once its certificates are
// in the IdentityStore: the address, ATAK's connection flags, and the
// fingerprints of the client identity and truststore. No password or key is
// in it, so it can be stored as plain data (Codable).
//
// legacyTls is the server's legacy TLS compatibility switch (ADR 0001, #316):
// ATAK 5.5's TLS 1.2 cipher lists for its connection, transfers, enrollment
// and HTTPS requests. A new server starts with it off. A server saved before
// the switch existed has no such key and decodes with it on, so a server
// that already connected keeps connecting (owner, 2026-12-05).

import Foundation

public struct ServerConfig: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var description: String
    public var address: ConnectString
    public var enabled: Bool
    public var useAuth: Bool
    public var cacheCredentials: String?
    public var enrollForCertificate: Bool
    public var enrollUseTrust: Bool
    /// The client identity's fingerprint; nil until one is imported or enrolled.
    public var identity: Fingerprint?
    /// The truststore's fingerprint; nil for a plain TCP server.
    public var truststore: Fingerprint?
    /// Legacy TLS compatibility: ATAK 5.5's TLS 1.2 cipher lists for this
    /// server, below the crypto floor (ADR 0001). TLS 1.3 is unaffected.
    public var legacyTls: Bool

    public init(id: UUID = UUID(), description: String, address: ConnectString, enabled: Bool = true,
                useAuth: Bool = false, cacheCredentials: String? = nil, enrollForCertificate: Bool = false,
                enrollUseTrust: Bool = true, identity: Fingerprint? = nil, truststore: Fingerprint? = nil,
                legacyTls: Bool = false) {
        self.id = id
        self.description = description
        self.address = address
        self.enabled = enabled
        self.useAuth = useAuth
        self.cacheCredentials = cacheCredentials
        self.enrollForCertificate = enrollForCertificate
        self.enrollUseTrust = enrollUseTrust
        self.identity = identity
        self.truststore = truststore
        self.legacyTls = legacyTls
    }

    private enum CodingKeys: String, CodingKey {
        case id, description, address, enabled, useAuth, cacheCredentials, enrollForCertificate, enrollUseTrust
        case identity, truststore, legacyTls
    }

    /// The synthesized decoding, but a server saved before legacyTls existed
    /// decodes with it on: it connected with 5.5's lists until then.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        description = try c.decode(String.self, forKey: .description)
        address = try c.decode(ConnectString.self, forKey: .address)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        useAuth = try c.decode(Bool.self, forKey: .useAuth)
        cacheCredentials = try c.decodeIfPresent(String.self, forKey: .cacheCredentials)
        enrollForCertificate = try c.decode(Bool.self, forKey: .enrollForCertificate)
        enrollUseTrust = try c.decode(Bool.self, forKey: .enrollUseTrust)
        identity = try c.decodeIfPresent(Fingerprint.self, forKey: .identity)
        truststore = try c.decodeIfPresent(Fingerprint.self, forKey: .truststore)
        legacyTls = try c.decodeIfPresent(Bool.self, forKey: .legacyTls) ?? Self.legacyTlsBeforeTheSwitch
    }

    /// What a server saved before the switch existed gets (owner, 2026-12-05).
    static let legacyTlsBeforeTheSwitch = true

    /// Whether an enrollment has what it trusts: the server's truststore,
    /// or the public CAs when enrollUseTrust is off (a quick connect).
    public var canEnroll: Bool { !enrollUseTrust || truststore != nil }

    /// The transport commo connects with: TCP as is, SSL and QUIC with the
    /// identity and truststore exported from `store`.
    public func transport(using store: IdentityStore) throws -> CommoTransport {
        guard address.proto != .tcp else { return .tcp }
        guard let truststore else { throw IdentityError("\(description): no truststore for \(address)") }
        guard let identity else {
            throw IdentityError(enrollForCertificate
                ? "\(description): no client certificate yet; this server enrolls for one"
                : "\(description): no client certificate for \(address)")
        }
        let credentials = try store.credentials(identity: identity, truststore: truststore)
        return address.proto == .quic ? .quic(credentials) : .ssl(credentials)
    }
}

extension IdentityStore {
    /// Imports every certificate a data package carries into the store and
    /// returns its servers as configs. A certificate the package gives no
    /// password for is refused: there is nothing to open it with.
    public func importServers(from package: DataPackage) throws -> [ServerConfig] {
        try package.servers.map { server in
            ServerConfig(description: server.description, address: server.address, enabled: server.enabled,
                         useAuth: server.useAuth, cacheCredentials: server.cacheCredentials,
                         enrollForCertificate: server.enrollForCertificate, enrollUseTrust: server.enrollUseTrust,
                         identity: try server.clientCertificate.map { try importIdentity($0) },
                         truststore: try server.truststore.map { try importTruststore($0) })
        }
    }

    private func importIdentity(_ certificate: DataPackage.Certificate) throws -> Fingerprint {
        try importIdentity(pkcs12: certificate.pkcs12, password: try Self.password(of: certificate))
    }

    private func importTruststore(_ certificate: DataPackage.Certificate) throws -> Fingerprint {
        try importTruststore(pkcs12: certificate.pkcs12, password: try Self.password(of: certificate))
    }

    private static func password(of certificate: DataPackage.Certificate) throws -> String {
        guard let password = certificate.password else {
            throw IdentityError("the package gives no password for \(certificate.fileName)")
        }
        return password
    }
}

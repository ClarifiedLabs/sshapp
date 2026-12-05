import Foundation
import Security
import CryptoKit

/// Represents an SSH key pair
struct SSHKey: Identifiable, Codable {
    let id: UUID
    let name: String
    let publicKey: String
    let fingerprint: String
    let createdAt: Date
    let keyType: KeyType

    enum KeyType: String, Codable, CaseIterable {
        case ecdsaP384 = "ecdsa-sha2-nistp384"
        case mldsa44Ed25519 = "ssh-mldsa44-ed25519"
        case secureEnclaveECDSA = "secureEnclaveECDSA"
        case ed25519 = "ed25519"

        var displayName: String {
            switch self {
            case .ecdsaP384: return "ECDSA P-384"
            case .ed25519: return "Ed25519"
            case .mldsa44Ed25519: return "ML-DSA-44 + Ed25519"
            case .secureEnclaveECDSA: return "Secure Enclave ECDSA"
            }
        }

        var canSyncWithICloud: Bool {
            switch self {
            case .ecdsaP384, .ed25519, .mldsa44Ed25519:
                return true
            case .secureEnclaveECDSA:
                return false
            }
        }
    }

    func renamed(to name: String) -> SSHKey {
        SSHKey(
            id: id,
            name: name,
            publicKey: publicKey.replacingOpenSSHComment(with: name),
            fingerprint: fingerprint,
            createdAt: createdAt,
            keyType: keyType
        )
    }
}

private extension String {
    func replacingOpenSSHComment(with comment: String) -> String {
        let parts = split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return self
        }
        return "\(parts[0]) \(parts[1]) \(comment)"
    }
}

enum SSHKeyGenerationError: LocalizedError {
    case secureEnclaveUnavailable
    case invalidPublicKey
    case invalidSignature
    case compositeKeyGenerationFailed
    case compositeSigningFailed

    var errorDescription: String? {
        switch self {
        case .secureEnclaveUnavailable:
            return "Secure Enclave is not available on this device."
        case .invalidPublicKey:
            return "Invalid SSH public key data."
        case .invalidSignature:
            return "Invalid ECDSA signature data."
        case .compositeKeyGenerationFailed:
            return "Could not generate the ML-DSA-44 key."
        case .compositeSigningFailed:
            return "Could not sign with the ML-DSA-44 + Ed25519 SSH key."
        }
    }
}

/// Service for generating and managing SSH keys
enum SSHKeyGenerator {
    static let defaultKeyType = SSHKey.KeyType.ecdsaP384

    static func isAvailable(_ keyType: SSHKey.KeyType) -> Bool {
        switch keyType {
        case .ecdsaP384, .ed25519, .mldsa44Ed25519:
            return true
        case .secureEnclaveECDSA:
            return SecureEnclave.isAvailable
        }
    }

    static func generateECDSAP384Key(name: String) -> (sshKey: SSHKey, privateKeyData: Data) {
        let privateKey = P384.Signing.PrivateKey()
        let key = makeECDSAKey(name: name, type: .ecdsaP384, curve: "nistp384",
                               x963Representation: privateKey.publicKey.x963Representation)
        return (key, privateKey.rawRepresentation)
    }

    /// Generate a new Ed25519 SSH key pair
    static func generateEd25519Key(name: String) throws -> (sshKey: SSHKey, privateKeyData: Data) {
        let privateKey = Curve25519.Signing.PrivateKey()
        let sshKey = softwarePublicKey(name: name, type: .ed25519, algorithm: "ssh-ed25519",
                                       publicBytes: privateKey.publicKey.rawRepresentation)

        return (sshKey, privateKey.rawRepresentation)
    }

    static func generateMLDSA44Ed25519Key(name: String) throws -> (sshKey: SSHKey, privateKeyData: Data) {
        var seeds = Data(count: Int(SSHAPP_MLDSA44_SEED_BYTES))
        var publicBytes = [UInt8](repeating: 0, count: Int(SSHAPP_MLDSA44_PUBLIC_BYTES))
        let generated = seeds.withUnsafeMutableBytes { seed in
            sshapp_mldsa44_generate(seed.bindMemory(to: UInt8.self).baseAddress, &publicBytes)
        }
        guard generated else { throw SSHKeyGenerationError.compositeKeyGenerationFailed }
        let edKey = Curve25519.Signing.PrivateKey()
        seeds.append(edKey.rawRepresentation)
        let type = SSHKey.KeyType.mldsa44Ed25519
        let sshKey = softwarePublicKey(name: name, type: type, algorithm: type.rawValue,
                                       publicBytes: Data(publicBytes) + edKey.publicKey.rawRepresentation)
        return (sshKey, seeds)
    }

    /// Generate a device-local Secure Enclave P-256 ECDSA key pair.
    static func generateSecureEnclaveECDSAKey(name: String) throws -> (sshKey: SSHKey, privateKeyData: Data) {
        guard SecureEnclave.isAvailable else {
            throw SSHKeyGenerationError.secureEnclaveUnavailable
        }

        guard let accessControl = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [],
            nil
        ) else {
            throw SSHKeyGenerationError.secureEnclaveUnavailable
        }

        let privateKey = try SecureEnclave.P256.Signing.PrivateKey(accessControl: accessControl)
        let key = makeECDSAKey(name: name, type: .secureEnclaveECDSA, curve: "nistp256",
                               x963Representation: privateKey.publicKey.x963Representation)
        return (key, privateKey.dataRepresentation)
    }

    private static func makeECDSAKey(name: String, type: SSHKey.KeyType, curve: String,
                                     x963Representation: Data) -> SSHKey {
        let algorithm = "ecdsa-sha2-\(curve)"
        let blob = makeECDSAPublicKeyBlob(curve: curve, x963Representation: x963Representation)
        return SSHKey(id: UUID(), name: name,
                      publicKey: formatOpenSSHPublicKey(keyType: algorithm, publicKeyBlob: blob, name: name),
                      fingerprint: calculateFingerprint(publicKeyBlob: blob), createdAt: Date(), keyType: type)
    }

    /// Produce the inner SSH signature blob for a public-key auth challenge,
    /// dispatched by key type. libssh2 wraps the returned bytes as
    /// `string(algorithm) || string(signature)`, so this returns only the
    /// algorithm-specific inner signature.
    static func signSSHPayload(keyType: SSHKey.KeyType, privateKeyData: Data, payload: Data) throws -> Data {
        switch keyType {
        case .ecdsaP384:
            let privateKey = try P384.Signing.PrivateKey(rawRepresentation: privateKeyData)
            let signature = try privateKey.signature(for: SHA384.hash(data: payload))
            return try encodeECDSASignatureBlob(rawSignature: signature.rawRepresentation)
        case .ed25519:
            return try signEd25519Payload(privateKeyData: privateKeyData, payload: payload)
        case .mldsa44Ed25519:
            return try signMLDSA44Ed25519(privateKeyData: privateKeyData, payload: payload)
        case .secureEnclaveECDSA:
            return try signSecureEnclaveECDSAPayload(privateKeyData: privateKeyData, payload: payload)
        }
    }

    private static func signMLDSA44Ed25519(privateKeyData: Data, payload: Data) throws -> Data {
        let edSeedSize = 32
        guard privateKeyData.count == Int(SSHAPP_MLDSA44_SEED_BYTES) + edSeedSize else {
            throw SSHKeyGenerationError.compositeSigningFailed
        }
        // OpenSSH 10.6's composite signs the same domain-separated message with both keys.
        // The zero byte encodes an empty application context. ML-DSA also takes the label as its FIPS 204 context.
        let label = "COMPSIG-MLDSA44-Ed25519-SHA512"
        var message = Array(("CompositeAlgorithmSignatures2025" + label).utf8)
        message.append(0)
        message.append(contentsOf: SHA512.hash(data: payload))
        var signature = [UInt8](repeating: 0, count: Int(SSHAPP_MLDSA44_SIGNATURE_BYTES))
        let signed = privateKeyData.withUnsafeBytes { seeds in
            sshapp_mldsa44_sign(seeds.bindMemory(to: UInt8.self).baseAddress, label,
                                message, message.count, &signature)
        }
        guard signed else { throw SSHKeyGenerationError.compositeSigningFailed }
        let edKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyData.suffix(edSeedSize))
        return try Data(signature) + edKey.signature(for: Data(message))
    }

    /// Sign an auth challenge with a raw Ed25519 private key. Ed25519 signs the
    /// message directly (no pre-hash); the 64-byte raw signature is exactly the
    /// inner `ssh-ed25519` signature libssh2 expects from the callback.
    static func signEd25519Payload(privateKeyData: Data, payload: Data) throws -> Data {
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyData)
        return try privateKey.signature(for: payload)
    }

    static func publicKeyBlob(fromOpenSSHPublicKey publicKey: String) throws -> Data {
        let parts = publicKey.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2,
              let keyData = Data(base64Encoded: String(parts[1])) else {
            throw SSHKeyGenerationError.invalidPublicKey
        }
        return keyData
    }

    static func signSecureEnclaveECDSAPayload(privateKeyData: Data, payload: Data) throws -> Data {
        let privateKey = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: privateKeyData)
        let digest = SHA256.hash(data: payload)
        let signature = try privateKey.signature(for: digest)
        return try encodeECDSASignatureBlob(rawSignature: signature.rawRepresentation)
    }

    static func makeECDSAPublicKeyBlob(curve: String, x963Representation: Data) -> Data {
        var keyData = Data()
        appendSSHString(&keyData, Data("ecdsa-sha2-\(curve)".utf8))
        appendSSHString(&keyData, Data(curve.utf8))
        appendSSHString(&keyData, x963Representation)
        return keyData
    }

    static func encodeECDSASignatureBlob(rawSignature: Data) throws -> Data {
        guard rawSignature.count == 64 || rawSignature.count == 96 else {
            throw SSHKeyGenerationError.invalidSignature
        }

        let width = rawSignature.count / 2
        let r = rawSignature.prefix(width)
        let s = rawSignature.suffix(width)

        var signature = Data()
        appendSSHMPInt(&signature, Data(r))
        appendSSHMPInt(&signature, Data(s))
        return signature
    }

    // MARK: - Binary encoding helpers

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var be = value.bigEndian
        data.append(Data(bytes: &be, count: 4))
    }

    private static func appendSSHString(_ data: inout Data, _ value: Data) {
        appendUInt32(&data, UInt32(value.count))
        data.append(value)
    }

    private static func appendSSHMPInt(_ data: inout Data, _ value: Data) {
        let stripped = Data(value.drop(while: { $0 == 0 }))
        guard let first = stripped.first else {
            appendUInt32(&data, 0)
            return
        }

        var encoded = Data()
        if first & 0x80 != 0 {
            encoded.append(0)
        }
        encoded.append(stripped)
        appendSSHString(&data, encoded)
    }

    private static func softwarePublicKey(name: String, type: SSHKey.KeyType,
                                          algorithm: String, publicBytes: Data) -> SSHKey {
        var blob = Data()
        appendSSHString(&blob, Data(algorithm.utf8))
        appendSSHString(&blob, publicBytes)
        return SSHKey(id: UUID(), name: name,
                      publicKey: formatOpenSSHPublicKey(keyType: algorithm, publicKeyBlob: blob, name: name),
                      fingerprint: calculateFingerprint(publicKeyBlob: blob), createdAt: Date(), keyType: type)
    }

    private static func formatOpenSSHPublicKey(keyType: String, publicKeyBlob: Data, name: String) -> String {
        return "\(keyType) \(publicKeyBlob.base64EncodedString()) \(name)"
    }

    /// Calculate SHA256 fingerprint of public key
    private static func calculateFingerprint(publicKeyBlob: Data) -> String {
        // SHA256 hash
        let hash = SHA256.hash(data: publicKeyBlob)

        // Format as colon-separated hex
        let fingerprint = hash.map { String(format: "%02x", $0) }.joined(separator: ":")
        return "SHA256:\(fingerprint)"
    }
}

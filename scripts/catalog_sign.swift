// CryptoKit keeps the publisher and the macOS client on the same Ed25519 wire format.
// The private key is read from a file, never passed on the command line as raw key data.
import CryptoKit
import Foundation

struct SignedCatalog: Codable {
    let payload: Data
    let signature: Data
}

enum SigningFailure: Error { case invalidCommand, keyCreationFailed, invalidSignature }

func catalogCommand(_ arguments: [String]) throws {
    guard arguments.count == 3 else { throw SigningFailure.invalidCommand }
    let destination = URL(fileURLWithPath: arguments[2])
    let input = FileHandle.standardInput
    let output = FileHandle.standardOutput
    switch arguments[1] {
    case "generate":
        let fd = open(destination.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw SigningFailure.keyCreationFailed }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: Curve25519.Signing.PrivateKey().rawRepresentation)
        try file.close()
    case "public", "sign":
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: destination))
        if arguments[1] == "public" {
            output.write(key.publicKey.rawRepresentation)
        } else {
            let payload = input.readDataToEndOfFile()
            let signed = try SignedCatalog(payload: payload, signature: key.signature(for: payload))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            output.write(try encoder.encode(signed))
        }
    case "verify":
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(contentsOf: destination))
        let signed = try JSONDecoder().decode(SignedCatalog.self, from: input.readDataToEndOfFile())
        guard key.isValidSignature(signed.signature, for: signed.payload) else { throw SigningFailure.invalidSignature }
        output.write(signed.payload)
    default:
        throw SigningFailure.invalidCommand
    }
}

do {
    try catalogCommand(CommandLine.arguments)
} catch {
    FileHandle.standardError.write(Data("Catalog key operation failed: \(error)\n".utf8))
    exit(1)
}

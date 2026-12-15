// update_signature.swift <public key> <signature> <archive>: exits 0 when the key verifies the archive's signature.
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
    let key = Data(base64Encoded: arguments[1]),
    let signature = Data(base64Encoded: arguments[2]),
    let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
    let archive = try? Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .mappedIfSafe)
else { exit(2) }
exit(publicKey.isValidSignature(signature, for: archive) ? 0 : 1)

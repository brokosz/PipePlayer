#!/usr/bin/env swift
// Checks an update's EdDSA signature against the public key the app ships
// with, so a release signed with the wrong private key fails in CI instead
// of in every installed copy:
//   scripts/verify_update_signature.swift <SUPublicEDKey> <zip> <edSignature>
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write(Data("usage: verify_update_signature.swift <public-key> <file> <signature>\n".utf8))
    exit(2)
}
guard let keyData = Data(base64Encoded: args[1]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      let signature = Data(base64Encoded: args[3]),
      let file = FileManager.default.contents(atPath: args[2]) else {
    FileHandle.standardError.write(Data("verify_update_signature: bad key, signature or file\n".utf8))
    exit(1)
}
guard key.isValidSignature(signature, for: file) else {
    FileHandle.standardError.write(Data("verify_update_signature: signature doesn't match the app's SUPublicEDKey\n".utf8))
    exit(1)
}
print("signature matches the app's public key")

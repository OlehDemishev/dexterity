// Ed25519 helper for scripts/tests/appcast_smoke_test.sh, independent of Sparkle's own code.
//   ed25519 public <seed-file>                       prints the public key of a base64 32-byte seed
//   ed25519 verify <public-key> <file> <signature>   exit 0 if the base64 signature of the file is valid
// The seed file holds a THROWAWAY test key; this tool never prints it.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: ed25519 public <seed-file> | verify <public-key> <file> <signature>") }

switch args[1] {
case "public":
    guard let text = try? String(contentsOfFile: args[2], encoding: .utf8),
          let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          seed.count == 32,
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed)
    else { fail("not a base64 32-byte seed") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "verify":
    guard args.count == 5,
          let publicData = Data(base64Encoded: args[2]),
          let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicData),
          let file = FileManager.default.contents(atPath: args[3]),
          let signature = Data(base64Encoded: args[4])
    else { fail("bad arguments") }
    exit(publicKey.isValidSignature(signature, for: file) ? 0 : 1)
default:
    fail("unknown command \(args[1])")
}

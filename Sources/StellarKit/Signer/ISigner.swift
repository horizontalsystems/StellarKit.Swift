import Foundation

/// Signs Stellar transactions on behalf of the kit, so that the kit never holds a secret seed or a private key.
///
/// - `publicKey`: the raw 32-byte ed25519 public key of the signing account (not the `G...` account id;
///   use `Kit.accountId(publicKey:)` to get it).
/// - `sign(hash:)`: receives the 32-byte transaction hash, which is the SHA-256 of the XDR-encoded
///   `TransactionSignaturePayload` (network id + envelope type + transaction). It must return the raw
///   64-byte ed25519 signature (`R | S`) made over these 32 bytes as the message, without any further hashing.
///
/// The kit builds the decorated signature (the hint is the last 4 bytes of `publicKey`) and verifies the
/// returned signature against `publicKey` and the hash before the transaction is returned or broadcast.
/// An error thrown by the signer (including `CancellationError`) is rethrown unchanged.
/// If the task is cancelled while the signer is working, the kit throws `CancellationError` and nothing is broadcast,
/// even when the signer returns a valid signature.
public protocol ISigner: Sendable {
    var publicKey: Data { get }
    func sign(hash: Data) async throws -> Data
}

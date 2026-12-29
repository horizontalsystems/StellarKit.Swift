import Foundation
import stellarsdk

enum TransactionSigner {
    private static let signatureHintSize = 4

    static func network(testNet: Bool) -> Network {
        testNet ? Network.testnet : Network.public
    }

    static func publicKey(signer: any ISigner) throws -> PublicKey {
        guard let publicKey = try? PublicKey([UInt8](signer.publicKey)) else {
            throw Kit.SignError.invalidPublicKey
        }

        return publicKey
    }

    static func accountId(signer: any ISigner) throws -> String {
        try publicKey(signer: signer).accountId
    }

    static func hash(transaction: Transaction, network: Network) throws -> Data {
        try transaction.transactionXDR.hash(network: network)
    }

    static func signature(hash: Data, keyPair: KeyPair) throws -> Data {
        guard keyPair.privateKey != nil else {
            throw StellarSDKError.invalidArgument(message: "KeyPair must contain the private key to be able to sign the transaction.")
        }

        return Data(keyPair.sign([UInt8](hash)))
    }

    static func sign(transaction: Transaction, signer: any ISigner, network: Network) async throws {
        let publicKey = try publicKey(signer: signer)
        let hash = try hash(transaction: transaction, network: network)
        let signature = try await signer.sign(hash: hash)
        try Task.checkCancellation()

        try add(signature: signature, publicKey: publicKey, hash: hash, transaction: transaction)
    }

    static func sign(transaction: Transaction, keyPair: KeyPair, network: Network) throws {
        let hash = try hash(transaction: transaction, network: network)
        let signature = try signature(hash: hash, keyPair: keyPair)

        try add(signature: signature, publicKey: keyPair.publicKey, hash: hash, transaction: transaction)
    }

    static func encodedEnvelope(transaction: Transaction) throws -> String {
        guard let encoded = try transaction.transactionXDR.toEnvelopeXDR().xdrEncoded else {
            throw Kit.SignError.cantEncodeBase64
        }

        return encoded
    }

    private static func add(signature: Data, publicKey: PublicKey, hash: Data, transaction: Transaction) throws {
        guard signature.count == 64 else {
            throw Kit.SignError.invalidSignatureLength
        }

        guard (try? publicKey.verify(signature: [UInt8](signature), message: [UInt8](hash))) == true else {
            throw Kit.SignError.invalidSignature
        }

        let hint = Data(publicKey.bytes.suffix(signatureHintSize))
        transaction.addSignature(signature: DecoratedSignatureXDR(hint: WrappedData4(hint), signature: signature))
    }
}

import Foundation
import stellarsdk

struct KeyPairSigner: ISigner, @unchecked Sendable {
    private let keyPair: KeyPair

    init(keyPair: KeyPair) {
        self.keyPair = keyPair
    }

    var publicKey: Data {
        Data(keyPair.publicKey.bytes)
    }

    func sign(hash: Data) throws -> Data {
        try TransactionSigner.signature(hash: hash, keyPair: keyPair)
    }
}

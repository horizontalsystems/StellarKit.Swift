import stellarsdk
import XCTest
@testable import StellarKit

final class SignerTests: XCTestCase {
    private let secretSeed = "SDJHRQF4GCMIIKAAAQ6IHY42X73FQFLHUULAPSKKD4DFDM7UXWWCRHBE"
    private let otherSecretSeed = "SCZANGBA5YHTNYVVV4C3U252E2B6P6F5T3U6MM63WBSBZATAQI3EBTQ4"
    private let destinationAccountId = "GDW6AUTBXTOC7FIKUO5BOO3OGLK4SF7ZPOBLMQHMZDI45J2Z6VXRB5NR"

    private var keyPair: KeyPair!
    private var otherKeyPair: KeyPair!

    override func setUpWithError() throws {
        keyPair = try KeyPair(secretSeed: secretSeed)
        otherKeyPair = try KeyPair(secretSeed: otherSecretSeed)
    }

    private func makeTransaction() throws -> Transaction {
        let source = stellarsdk.Account(keyPair: try KeyPair(accountId: keyPair.accountId), sequenceNumber: 1234)
        let payment = try PaymentOperation(
            sourceAccountId: nil,
            destinationAccountId: destinationAccountId,
            asset: stellarsdk.Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            amount: 1.5
        )

        return try Transaction(sourceAccount: source, operations: [payment], memo: Memo.text("memo"))
    }

    private func unsignedEnvelope() throws -> String {
        try makeTransaction().encodedEnvelope()
    }

    private func signer(_ sign: @escaping @Sendable (Data) async throws -> Data) -> TestSigner {
        TestSigner(publicKey: Data(keyPair.publicKey.bytes), handler: sign)
    }

    private func keyPairSigner(_ keyPair: KeyPair) -> @Sendable (Data) async throws -> Data {
        let seed = keyPair.secretSeed!
        return { hash in try Data(KeyPair(secretSeed: seed).sign([UInt8](hash))) }
    }

    private func assertThrows(_ expected: Kit.SignError, _ block: () async throws -> some Any, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await block()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as Kit.SignError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }

    func testAccountIdFromPublicKey() throws {
        XCTAssertEqual(keyPair.accountId, "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D")
        XCTAssertEqual(try Kit.accountId(publicKey: Data(keyPair.publicKey.bytes)), keyPair.accountId)
        XCTAssertThrowsError(try Kit.accountId(publicKey: Data(repeating: 1, count: 31)))
        XCTAssertThrowsError(try Kit.accountId(publicKey: Data(repeating: 1, count: 33)))
    }

    @available(*, deprecated)
    func testSameEnvelopeThroughKeyPairAndSigner() async throws {
        let envelope = try unsignedEnvelope()

        for testNet in [false, true] {
            let network = testNet ? Network.testnet : Network.public

            let reference = try Transaction(envelopeXdr: envelope)
            try reference.sign(keyPair: keyPair, network: network)
            let expected = try reference.encodedEnvelope()

            let old = try Kit.sign(transactionEnvelope: envelope, keyPair: keyPair, testNet: testNet)
            let new = try await Kit.sign(transactionEnvelope: envelope, signer: signer(keyPairSigner(keyPair)), testNet: testNet)
            let wrapped = try await Kit.sign(transactionEnvelope: envelope, signer: KeyPairSigner(keyPair: keyPair), testNet: testNet)

            XCTAssertEqual(old, expected)
            XCTAssertEqual(new, expected)
            XCTAssertEqual(wrapped, expected)
            XCTAssertNotEqual(new, envelope)
        }
    }

    func testSignerReceivesTransactionHash() async throws {
        let envelope = try unsignedEnvelope()
        let received = Box()

        let sign = keyPairSigner(keyPair)
        _ = try await Kit.sign(transactionEnvelope: envelope, signer: signer { hash in
            received.value = hash
            return try await sign(hash)
        })

        let expected = try Transaction(envelopeXdr: envelope).getTransactionHashData(network: Network.public)
        XCTAssertEqual(received.value, expected)
        XCTAssertEqual(received.value?.count, 32)
    }

    func testSignedEnvelopeHasVerifiableDecoratedSignature() async throws {
        let signed = try await Kit.sign(transactionEnvelope: try unsignedEnvelope(), signer: signer(keyPairSigner(keyPair)))

        let transaction = try Transaction(envelopeXdr: signed)
        let signatures = transaction.transactionXDR.signatures
        XCTAssertEqual(signatures.count, 1)
        XCTAssertEqual(signatures[0].hint.wrapped, Data(keyPair.publicKey.bytes.suffix(4)))

        let hash = try transaction.getTransactionHashData(network: Network.public)
        XCTAssertTrue(try keyPair.verify(signature: [UInt8](signatures[0].signature), message: [UInt8](hash)))
    }

    func testKeepsExistingSignatures() async throws {
        let transaction = try makeTransaction()
        try transaction.sign(keyPair: otherKeyPair, network: Network.public)

        let signed = try await Kit.sign(transactionEnvelope: try transaction.encodedEnvelope(), signer: signer(keyPairSigner(keyPair)))

        let signatures = try Transaction(envelopeXdr: signed).transactionXDR.signatures
        XCTAssertEqual(signatures.count, 2)
        XCTAssertEqual(signatures[0].hint.wrapped, Data(otherKeyPair.publicKey.bytes.suffix(4)))
        XCTAssertEqual(signatures[1].hint.wrapped, Data(keyPair.publicKey.bytes.suffix(4)))
    }

    func testRejectsSignatureFromAnotherKey() async throws {
        let envelope = try unsignedEnvelope()
        let signer = signer(keyPairSigner(otherKeyPair))

        await assertThrows(.invalidSignature) {
            try await Kit.sign(transactionEnvelope: envelope, signer: signer)
        }
    }

    func testRejectsSignatureOverOtherBytes() async throws {
        let envelope = try unsignedEnvelope()
        let sign = keyPairSigner(keyPair)
        let signer = signer { hash in
            var other = hash
            other[0] ^= 0x01
            return try await sign(other)
        }

        await assertThrows(.invalidSignature) {
            try await Kit.sign(transactionEnvelope: envelope, signer: signer)
        }
    }

    func testRejectsSignatureForAnotherNetwork() async throws {
        let envelope = try unsignedEnvelope()
        let testNetHash = try Transaction(envelopeXdr: envelope).getTransactionHashData(network: Network.testnet)
        let sign = keyPairSigner(keyPair)
        let signer = signer { _ in try await sign(testNetHash) }

        await assertThrows(.invalidSignature) {
            try await Kit.sign(transactionEnvelope: envelope, signer: signer, testNet: false)
        }
    }

    func testRejectsSignatureOfWrongLength() async throws {
        let envelope = try unsignedEnvelope()
        let sign = keyPairSigner(keyPair)

        for signer in [
            signer { hash in try await sign(hash).dropLast() },
            signer { hash in try await sign(hash) + Data([0]) },
            signer { _ in Data() },
        ] {
            await assertThrows(.invalidSignatureLength) {
                try await Kit.sign(transactionEnvelope: envelope, signer: signer)
            }
        }
    }

    func testRejectsInvalidPublicKey() async throws {
        let envelope = try unsignedEnvelope()
        let called = Box()
        let signer = TestSigner(publicKey: Data(keyPair.publicKey.bytes.dropLast())) { hash in
            called.value = hash
            return Data(repeating: 0, count: 64)
        }

        await assertThrows(.invalidPublicKey) {
            try await Kit.sign(transactionEnvelope: envelope, signer: signer)
        }
        XCTAssertNil(called.value)
    }

    func testRethrowsSignerError() async throws {
        let envelope = try unsignedEnvelope()

        do {
            _ = try await Kit.sign(transactionEnvelope: envelope, signer: signer { _ in throw TestError.declined })
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? TestError, .declined)
        }

        do {
            _ = try await Kit.sign(transactionEnvelope: envelope, signer: signer { _ in throw CancellationError() })
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testSendFailsBeforeSubmittingWhenSignerFails() async throws {
        let api = StellarApi(sdk: StellarSDK(withHorizonUrl: "http://127.0.0.1:1"), testNet: false)
        let transaction = try makeTransaction()

        do {
            _ = try await api.send(signer: signer { _ in throw CancellationError() }, transaction: transaction)
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }

        do {
            _ = try await api.send(signer: signer(keyPairSigner(otherKeyPair)), transaction: transaction)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? Kit.SignError, .invalidSignature)
        }

        XCTAssertTrue(transaction.transactionXDR.signatures.isEmpty)
    }

    func testCancellationDuringSigningStopsBeforeSubmitting() async throws {
        let api = StellarApi(sdk: StellarSDK(withHorizonUrl: "http://127.0.0.1:1"), testNet: false)
        let transaction = try makeTransaction()
        let sign = keyPairSigner(keyPair)
        let signer = signer { hash in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await sign(hash)
        }

        let task = Task { try await api.send(signer: signer, transaction: transaction) }

        do {
            _ = try await task.value
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }

        XCTAssertTrue(transaction.transactionXDR.signatures.isEmpty)
    }

    @available(*, deprecated)
    func testKeyPairWithoutPrivateKeyStillThrows() throws {
        let publicOnly = try KeyPair(accountId: keyPair.accountId)

        XCTAssertThrowsError(try Kit.sign(transactionEnvelope: try unsignedEnvelope(), keyPair: publicOnly)) { error in
            guard case StellarSDKError.invalidArgument = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }
}

private struct TestSigner: ISigner {
    let publicKey: Data
    let handler: @Sendable (Data) async throws -> Data

    func sign(hash: Data) async throws -> Data {
        try await handler(hash)
    }
}

private final class Box: @unchecked Sendable {
    var value: Data?
}

private enum TestError: Error {
    case declined
}

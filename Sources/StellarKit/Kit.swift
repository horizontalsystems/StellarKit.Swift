import Combine
import Foundation
import GRDB
import HsExtensions
import HsToolKit
import stellarsdk

public class Kit {
    private let accountId: String

    private let apiListener: IApiListener
    private let accountManager: AccountManager
    private let operationManager: OperationManager
    private let transactionSender: TransactionSender
    private let logger: Logger?

    private var cancellables = Set<AnyCancellable>()
    private var tasks = Set<AnyTask>()

    private var started = false

    init(accountId: String, apiListener: IApiListener, accountManager: AccountManager, operationManager: OperationManager, transactionSender: TransactionSender, logger: Logger?) {
        self.accountId = accountId
        self.apiListener = apiListener
        self.accountManager = accountManager
        self.operationManager = operationManager
        self.transactionSender = transactionSender
        self.logger = logger

        apiListener.operationPublisher
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)

        accountManager.$account
            .sink { [weak self] in self?.handle(account: $0) }
            .store(in: &cancellables)
    }

    private func handle(account: Account?) {
        if started, !apiListener.started, account != nil {
            apiListener.start(accountId: accountId)
        }
    }
}

public extension Kit {
    var syncState: SyncState {
        accountManager.syncState
    }

    var syncStatePublisher: AnyPublisher<SyncState, Never> {
        accountManager.$syncState.eraseToAnyPublisher()
    }

    var operationSyncState: SyncState {
        operationManager.syncState
    }

    var operationSyncStatePublisher: AnyPublisher<SyncState, Never> {
        operationManager.$syncState.eraseToAnyPublisher()
    }

    var account: Account? {
        accountManager.account
    }

    var accountPublisher: AnyPublisher<Account?, Never> {
        accountManager.$account.eraseToAnyPublisher()
    }

    var addedAssetPublisher: AnyPublisher<[Asset], Never> {
        accountManager.addedAssetPublisher
    }

    var receiveAddress: String {
        accountId
    }

    func operations(tagQuery: TagQuery, pagingToken: String? = nil, descending: Bool, limit: Int? = nil)
        -> [TxOperation]
    {
        operationManager.operations(tagQuery: tagQuery, pagingToken: pagingToken, descending: descending, limit: limit)
    }

    func operationPublisher(tagQuery: TagQuery) -> AnyPublisher<OperationInfo, Never> {
        operationManager.operationPublisher(tagQuery: tagQuery)
    }

    func operationAssets() -> [Asset] {
        operationManager.assets()
    }

    func sync() {
        accountManager.sync()
        operationManager.sync()
    }

    func startListener() {
        started = true

        if account != nil {
            apiListener.start(accountId: accountId)
        }
    }

    func stopListener() {
        started = false
        apiListener.stop()
    }

    func baseFee() async throws -> Decimal {
        1000 / 10_000_000
    }

    func createAccountOperation(destinationAccountId: String, amount: Decimal) throws -> stellarsdk.Operation {
        try transactionSender.createAccountOperation(destinationAccountId: destinationAccountId, amount: amount)
    }

    func paymentOperation(asset: Asset, destinationAccountId: String, amount: Decimal) throws -> stellarsdk.Operation {
        try transactionSender.paymentOperation(asset: asset, destinationAccountId: destinationAccountId, amount: amount)
    }

    func changeTrustOperation(asset: Asset, limit: Decimal?) throws -> stellarsdk.Operation {
        try transactionSender.changeTrustOperation(asset: asset, limit: limit)
    }

    static func validate(accountId: String) throws {
        _ = try PublicKey(accountId: accountId)
    }
}

public extension Kit {
    static func clear(exceptFor excludedFiles: [String]) throws {
        let fileManager = FileManager.default
        let fileUrls = try fileManager.contentsOfDirectory(
            at: dataDirectoryUrl(), includingPropertiesForKeys: nil
        )

        for filename in fileUrls {
            if !excludedFiles.contains(where: { filename.lastPathComponent.contains($0) }) {
                try fileManager.removeItem(at: filename)
            }
        }
    }

    static func instance(accountId: String, testNet: Bool = false, walletId: String, minLogLevel: Logger.Level = .error) throws -> Kit {
        let logger = Logger(minLogLevel: minLogLevel)
        let uniqueId = "\(walletId)-\(testNet)"

        let databaseURL = try dataDirectoryUrl().appendingPathComponent(
            "stellar-\(uniqueId).sqlite")

        let dbPool = try DatabasePool(path: databaseURL.path)

        let api = api(testNet: testNet)

        let accountStorage = try AccountStorage(dbPool: dbPool)
        let accountManager = try AccountManager(
            accountId: accountId, api: api, storage: accountStorage, logger: logger
        )

        let operationStorage = try OperationStorage(dbPool: dbPool)
        let operationManager = OperationManager(
            accountId: accountId, api: api, storage: operationStorage, logger: logger
        )

        let transactionSender = TransactionSender(accountId: accountId)

        let kit = Kit(
            accountId: accountId,
            apiListener: api,
            accountManager: accountManager,
            operationManager: operationManager,
            transactionSender: transactionSender,
            logger: logger
        )

        return kit
    }

    static func accountId(publicKey: Data) throws -> String {
        guard let publicKey = try? PublicKey([UInt8](publicKey)) else {
            throw SignError.invalidPublicKey
        }

        return publicKey.accountId
    }

    static func send(operations: [stellarsdk.Operation], memo: Memo = Memo.none, signer: any ISigner, testNet: Bool = false) async throws -> String {
        let api = api(testNet: testNet)
        return try await api.sendTransaction(signer: signer, operations: operations, memo: memo)
    }

    static func send(transaction: Transaction, signer: any ISigner, testNet: Bool = false) async throws -> String {
        let api = api(testNet: testNet)
        return try await api.send(signer: signer, transaction: transaction)
    }

    static func send(transactionEnvelope: String, signer: any ISigner, testNet: Bool = false) async throws -> String {
        let transaction = try Transaction(envelopeXdr: transactionEnvelope)
        return try await send(transaction: transaction, signer: signer, testNet: testNet)
    }

    static func sign(transactionEnvelope: String, signer: any ISigner, testNet: Bool = false) async throws -> String {
        let transaction = try Transaction(envelopeXdr: transactionEnvelope)
        try await TransactionSigner.sign(transaction: transaction, signer: signer, network: TransactionSigner.network(testNet: testNet))
        return try TransactionSigner.encodedEnvelope(transaction: transaction)
    }

    @available(*, deprecated, message: "Use send(operations:memo:signer:testNet:) with an ISigner, so that the secret seed is not handed to the kit")
    static func send(operations: [stellarsdk.Operation], memo: Memo = Memo.none, keyPair: KeyPair, testNet: Bool = false) async throws -> String {
        try await send(operations: operations, memo: memo, signer: KeyPairSigner(keyPair: keyPair), testNet: testNet)
    }

    @available(*, deprecated, message: "Use send(transaction:signer:testNet:) with an ISigner, so that the secret seed is not handed to the kit")
    static func send(transaction: Transaction, keyPair: KeyPair, testNet: Bool = false) async throws -> String {
        try await send(transaction: transaction, signer: KeyPairSigner(keyPair: keyPair), testNet: testNet)
    }

    @available(*, deprecated, message: "Use send(transactionEnvelope:signer:testNet:) with an ISigner, so that the secret seed is not handed to the kit")
    static func send(transactionEnvelope: String, keyPair: KeyPair, testNet: Bool = false) async throws -> String {
        try await send(transactionEnvelope: transactionEnvelope, signer: KeyPairSigner(keyPair: keyPair), testNet: testNet)
    }

    @available(*, deprecated, message: "Use sign(transactionEnvelope:signer:testNet:) with an ISigner, so that the secret seed is not handed to the kit")
    static func sign(transactionEnvelope: String, keyPair: KeyPair, testNet: Bool = false) throws -> String {
        let transaction = try Transaction(envelopeXdr: transactionEnvelope)
        try TransactionSigner.sign(transaction: transaction, keyPair: keyPair, network: TransactionSigner.network(testNet: testNet))
        return try TransactionSigner.encodedEnvelope(transaction: transaction)
    }

    func transaction(transactionEnvelope: String) throws -> Transaction {
        return try Transaction(envelopeXdr: transactionEnvelope)
    }
    
    func estimateFee(transactionEnvelope: String) throws -> Int {
        let envelope = try TransactionEnvelopeXDR(fromBase64: transactionEnvelope)
        let fee = envelope.txFee
        
        return Int(fee)
    }

    static func account(accountId: String, testNet: Bool = false) async throws -> Account? {
        let api = api(testNet: testNet)
        return try await api.getAccountDetails(accountId: accountId)
    }

    private static func api(testNet: Bool) -> IApi & IApiListener {
        let sdk = testNet ? StellarSDK.testNet() : StellarSDK.publicNet()
        return StellarApi(sdk: sdk, testNet: testNet)
    }

    private static func dataDirectoryUrl() throws -> URL {
        let fileManager = FileManager.default

        let url =
            try fileManager
                .url(
                    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
                    create: true
                )
                .appendingPathComponent("stellar-kit", isDirectory: true)

        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)

        return url
    }
}

public extension Kit {
    enum SyncError: Error {
        case notStarted
    }

    enum SendError: Error {
        case noTransactionSender
        case invalidAsset
    }
    
    enum SignError: Error {
        case cantEncodeBase64
        case invalidPublicKey
        case invalidSignatureLength
        case invalidSignature
    }
}

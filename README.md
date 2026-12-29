# StellarKit.Swift

`StellarKit.Swift` is a native (Swift) toolkit for Stellar blockchain. It's implemented and used by [Unstoppable Wallet](https://github.com/horizontalsystems/unstoppable-wallet-ios), a multi-currency crypto wallet.

## Installation

### Swift Package Manager

[Swift Package Manager](https://www.swift.org/package-manager) is a dependency manager for Swift projects. You can install it with the following command:

```swift
dependencies: [
    .package(url: "https://github.com/horizontalsystems/StellarKit.Swift.git", .upToNextMajor(from: "1.0.8"))
]
```

## Prerequisites

* Xcode 15.0+
* Swift 5.5+
* iOS 16+

## Quick Start

### 1. Create and Prepare StellarKit 

```swift
let stellarKit = try Kit.instance(
    accountId: "STELLAR_ACCOUNT_ID",
    testNet: false,
    walletId: "WALLET_UNIQUE_ID", // any unique id, used to distinguish multiple StellarKit instances
    minLogLevel: .error
)

stellarKit.sync()
```

Any time later kit can be synced manually by calling `sync()` method. 

### 2. Get Data from StellarKit

#### 2.1. Sync States

```swift
// Get account sync state
stellarKit.syncState
stellarKit.syncStatePublisher

// Get operation sync state
stellarKit.operationSyncState
stellarKit.operationSyncStatePublisher
```

Sync state is enum with the following cases:

```swift
enum SyncState {
    case synced
    case syncing
    case notSynced(error: Error)
}
```

#### 2.2. Account

Account is `optional`. If account has `synced` sync state, but is `nil` - this means that account does not yet exist in blockchain.

```swift
// Get currently synced account
stellarKit.account
stellarKit.accountPublisher
```

Account and Asset structures:

```swift
struct Account {
    let subentryCount: UInt
    let assetBalanceMap: [Asset: AssetBalance]
}

enum Asset {
    case native
    case asset(code: String, issuer: String)
}

struct AssetBalance {
    let asset: Asset
    let balance: Decimal
    let limit: Decimal?
}
```

#### 2.3. Receive Address

```swift
// Get receive address
stellarKit.receiveAddress
```

### 3. Listening to Operation Stream

Starts listening to operation stream and handle automatic syncing of kit when any new operation is received

```swift
stellarKit.startListener()
stellarKit.stopListener()
```

### 4. Send Transaction

The kit never needs the secret seed or the private key of the account. Transactions are signed through an `ISigner`, which you implement on top of your key storage (keychain, hardware key, etc.):

```swift
public protocol ISigner: Sendable {
    var publicKey: Data { get }
    func sign(hash: Data) async throws -> Data
}
```

* `publicKey` is the raw 32-byte ed25519 public key of the account. `Kit.accountId(publicKey:)` converts it to the `G...` account id.
* `sign(hash:)` receives the 32-byte transaction hash (SHA-256 of the network id prefixed signature payload) and returns the raw 64-byte ed25519 signature over these bytes.

The kit builds the transaction, computes the hash, and verifies the returned signature against `publicKey` before anything is returned or broadcast. A signature made by another key, over other bytes or of a wrong length is refused with `Kit.SignError` (`invalidSignature`, `invalidSignatureLength`, `invalidPublicKey`). An error thrown by the signer (e.g. `CancellationError`) is rethrown unchanged. If the task is cancelled while the signer is working, `CancellationError` is thrown and nothing is broadcast.

```swift
struct MySigner: ISigner {
    let publicKey: Data

    func sign(hash: Data) async throws -> Data {
        // read the key from a secure storage, sign and return 64 bytes
    }
}
```

The methods taking a `KeyPair` still work, but are deprecated.

#### 4.1. Prepare Asset

```swift
let nativeAsset = Asset.native
let asset = Asset.asset(code: "CODE", issuer: "ISSUER")
```

#### 4.2. Supported Operations

```swift
let paymentOperation = try stellarKit.paymentOperation(
    asset: asset, // or nativeAsset
    destinationAccountId: "destination_account_id",
    amount: 1.23
)
```

```swift
let createAccountOperation = try stellarKit.createAccountOperation(
    destinationAccountId: "destination_account_id",
    amount: 1.23
)
```

```swift
let changeTrustOperation = try stellarKit.changeTrustOperation(
    asset: asset,
    limit: nil // nil for unlimited or any other amount
)
```

#### 4.3. Send Transaction

```swift
let txId = try await StellarKit.Kit.send(
    operations: [paymentOperation],
    memo: Memo.text("memo_here"),
    signer: signer,
    testNet: false
)
```

#### 4.4. Sign or Send an Existing Transaction Envelope

For transactions built elsewhere (swaps, WalletConnect), pass the base64 XDR envelope:

```swift
let signedEnvelope = try await StellarKit.Kit.sign(transactionEnvelope: xdr, signer: signer)

let txId = try await StellarKit.Kit.send(transactionEnvelope: xdr, signer: signer)
```

## Example Project

All features of the library are used in example project located in `Demo App` folder. It can be referred as a starting point for usage of the library.

## License

The `StellarKit.Swift` toolkit is open source and available under the terms of the [MIT License](https://github.com/horizontalsystems/StellarKit.Swift/blob/master/LICENSE).

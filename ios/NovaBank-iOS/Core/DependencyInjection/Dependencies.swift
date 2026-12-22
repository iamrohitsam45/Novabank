import Foundation

/// Everything features need, as protocols. Built once by `AppContainer`, or by a test.
struct Dependencies: Sendable {
    var auth: any AuthRepository
    var stepUp: any StepUpRepository
    var accounts: any AccountRepository
    var transfers: any TransferRepository
    var transactions: any TransactionRepository
    var cards: any CardRepository
    var planning: any PlanningRepository
    var bills: any BillRepository
    var notifications: any NotificationRepository
    var profile: any ProfileRepository
    var pinVerifier: PINVerifier
    var biometrics: any BiometricAuthenticating
    var deviceKey: any DeviceKeySigning
}

extension Dependencies {
    /// Wires the real repositories to any transport: URLSession, a stub, or the in-app demo server.
    static func live(
        baseURL: URL, transport: any HTTPTransport, secureStore: any SecureStore, cache: any CacheStore, session: SessionStore, deviceName: String,
        hasher: any PINHasher, biometrics: any BiometricAuthenticating, deviceKey: any DeviceKeySigning, retryPolicy: RetryPolicy = RetryPolicy()
    ) -> Dependencies {
        let api = APIClient(baseURL: baseURL, transport: transport, session: session, retryPolicy: retryPolicy)
        let offline = OfflineCache(store: cache)
        let documents = DocumentStore()
        let verifier = PINVerifier(store: secureStore, hasher: hasher)
        return Dependencies(
            auth: RemoteAuthRepository(api: api, device: DeviceIdentity(store: secureStore, name: deviceName), cache: offline, documents: documents, pinVerifier: verifier, deviceKey: deviceKey),
            stepUp: RemoteStepUpRepository(api: api, deviceKey: deviceKey),
            accounts: RemoteAccountRepository(api: api, cache: offline, documents: documents),
            transfers: RemoteTransferRepository(api: api),
            transactions: RemoteTransactionRepository(api: api, cache: offline, documents: documents),
            cards: RemoteCardRepository(api: api),
            planning: RemotePlanningRepository(api: api),
            bills: RemoteBillRepository(api: api),
            notifications: RemoteNotificationRepository(api: api),
            profile: RemoteProfileRepository(api: api),
            pinVerifier: verifier, biometrics: biometrics, deviceKey: deviceKey
        )
    }
}

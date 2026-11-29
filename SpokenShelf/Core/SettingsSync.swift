import Foundation

/// Where synced settings travel: iCloud's key-value store in the app, an
/// in-memory one in tests (two of them joined stand in for two devices).
@MainActor
protocol CloudKeyValueStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    /// Every key the store holds.
    var keys: [String] { get }
    /// Called when another device changed something.
    var onExternalChange: (() -> Void)? { get set }
    func synchronize()
}

/// Keeps a chosen set of `UserDefaults` keys the same on every device
/// signed in to one iCloud account. It knows nothing of what the keys
/// mean: it mirrors values, and tells the app which keys it changed.
///
/// One rule, `reconcile`, serves launch, a local change and a change from
/// another device: per key, the side written last wins. Each write carries
/// a time, kept beside the value in the cloud and remembered locally, so a
/// device can tell "the cloud has something newer than I have seen" from
/// "I changed this since".
@MainActor
final class SettingsSync {
    static let enabledKey = "settings.icloudSync"
    /// The newest settings layout this build understands. A cloud copy
    /// written by a newer build is left alone.
    static let layoutVersion = 2
    static let versionKey = "settings.layoutVersion"
    /// A value larger than this is not sent: the whole store holds 1 MB.
    static let largestValue = 200_000

    private let defaults: UserDefaults
    private let cloud: CloudKeyValueStore
    private let keys: Set<String>
    private let prefixes: [String]
    private let now: () -> Date
    nonisolated(unsafe) private var observer: NSObjectProtocol?
    private var isApplying = false
    private var isStarted = false
    /// Told which keys were replaced by another device's values.
    var onPulled: (([String]) -> Void)?

    init(defaults: UserDefaults, cloud: CloudKeyValueStore, keys: [String], prefixes: [String] = [], now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.cloud = cloud
        self.keys = Set(keys)
        self.prefixes = prefixes
        self.now = now
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// On unless turned off; the choice itself stays on this device.
    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            let was = isEnabled
            isApplying = true
            defaults.set(newValue, forKey: Self.enabledKey)
            // Off: remember each value as it stands, so that a change made
            // while off is known for one when sync comes back on, and is
            // sent, not overwritten by what the cloud held meanwhile.
            if was, !newValue { defaults.set(try? PropertyListSerialization.data(fromPropertyList: syncedValues(), format: .binary, options: 0), forKey: Self.shadowKey) }
            isApplying = false
            if newValue, !was, isStarted {
                changedWhileOff = keysChangedSinceShadow()
                defaults.removeObject(forKey: Self.shadowKey)
                reconcile()
                changedWhileOff = []
            }
        }
    }

    /// Begins mirroring: brings this device and the cloud into step, then
    /// follows changes from either side.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        cloud.onExternalChange = { [weak self] in self?.reconcile() }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.localChanged() }
        }
        cloud.synchronize()
        reconcile()
    }

    private func localChanged() {
        // Writing a pulled value is not a local change.
        guard !isApplying else { return }
        reconcile()
    }

    private static let shadowKey = "icloud.valuesWhenTurnedOff"
    /// Keys the listener changed while sync was off; they go to the cloud
    /// when it is turned on again.
    private var changedWhileOff: Set<String> = []

    private func syncedValues() -> [String: Any] {
        defaults.dictionaryRepresentation().filter { isSynced($0.key) }
    }

    private func keysChangedSinceShadow() -> Set<String> {
        guard let data = defaults.data(forKey: Self.shadowKey),
              let shadow = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        let now = syncedValues()
        return Set(Set(shadow.keys).union(now.keys).filter { !Self.same(shadow[$0], now[$0]) })
    }

    private func isSynced(_ key: String) -> Bool {
        keys.contains(key) || prefixes.contains { key.hasPrefix($0) }
    }

    private static func stampKey(_ key: String) -> String { "at." + key }
    private func localStampKey(_ key: String) -> String { "icloud.seen." + key }

    private var isReconciling = false
    private var reconcileAgain = false

    /// Brings both sides into step, key by key.
    func reconcile() {
        guard isEnabled, isStarted else { return }
        // A change that arrives while this runs is taken in a pass of its
        // own afterwards, not in the middle of this one.
        guard !isReconciling else { reconcileAgain = true; return }
        isReconciling = true
        defer {
            isReconciling = false
            if reconcileAgain {
                reconcileAgain = false
                reconcile()
            }
        }
        // A newer build's settings may mean things this one does not know.
        if let version = cloud.object(forKey: Self.versionKey) as? Int, version > Self.layoutVersion { return }

        let cloudKeys = cloud.keys.filter { !$0.hasPrefix("at.") && isSynced($0) }
        let localKeys = defaults.dictionaryRepresentation().keys.filter(isSynced)
        var pulled: [String] = []
        var pushedAny = false
        for key in Set(cloudKeys).union(localKeys).sorted() {
            let local = defaults.object(forKey: key)
            let remote = cloud.object(forKey: key)
            let seen = defaults.double(forKey: localStampKey(key))
            let written = cloud.object(forKey: Self.stampKey(key)) as? Double ?? 0
            if Self.same(local, remote) {
                if written > seen { remember(written, for: key) }
                continue
            }
            // Two devices each added to a dictionary (one book's speed
            // here, another's there): keep both. Where both set the same
            // entry at once, one of the two values is kept; which is not
            // promised, since only the dictionary as a whole has a time.
            if let mine = local as? [String: Any], let theirs = remote as? [String: Any] {
                let cloudIsNewer = written > seen && !changedWhileOff.contains(key)
                let merged = cloudIsNewer ? mine.merging(theirs) { _, cloud in cloud } : theirs.merging(mine) { device, _ in device }
                let stamp = max(now().timeIntervalSince1970, written + 0.001)
                if !Self.same(merged, mine) {
                    isApplying = true
                    defaults.set(merged, forKey: key)
                    isApplying = false
                    pulled.append(key)
                }
                if !Self.same(merged, theirs), Self.size(of: merged) <= Self.largestValue {
                    cloud.set(merged, forKey: key)
                    cloud.set(stamp, forKey: Self.stampKey(key))
                    remember(stamp, for: key)
                    pushedAny = true
                } else {
                    remember(max(written, seen), for: key)
                }
                continue
            }
            if written > seen, !changedWhileOff.contains(key) {
                // The cloud has a write this device has not seen.
                isApplying = true
                if let remote { defaults.set(remote, forKey: key) } else { defaults.removeObject(forKey: key) }
                isApplying = false
                remember(written, for: key)
                pulled.append(key)
            } else {
                // Changed here since the cloud's value was last seen.
                if let local, Self.size(of: local) > Self.largestValue { continue }
                let stamp = max(now().timeIntervalSince1970, written + 0.001)
                cloud.set(local, forKey: key)
                cloud.set(stamp, forKey: Self.stampKey(key))
                remember(stamp, for: key)
                pushedAny = true
            }
        }
        if pushedAny {
            cloud.set(Self.layoutVersion, forKey: Self.versionKey)
            cloud.synchronize()
        }
        if !pulled.isEmpty { onPulled?(pulled) }
    }

    private func remember(_ stamp: Double, for key: String) {
        isApplying = true
        defaults.set(stamp, forKey: localStampKey(key))
        isApplying = false
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a as NSObject, let b as NSObject): a.isEqual(b)
        default: false
        }
    }

    private static func size(of value: Any) -> Int {
        (try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).count) ?? 0
    }
}

/// iCloud's key-value store. Without the iCloud capability, or signed out
/// of iCloud, it holds nothing and changes nothing, and the app is as it
/// was.
@MainActor
final class UbiquitousCloudStore: CloudKeyValueStore {
    private let store = NSUbiquitousKeyValueStore.default
    nonisolated(unsafe) private var observer: NSObjectProtocol?
    var onExternalChange: (() -> Void)?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onExternalChange?() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func object(forKey key: String) -> Any? { store.object(forKey: key) }
    func set(_ value: Any?, forKey key: String) {
        if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
    }
    var keys: [String] { Array(store.dictionaryRepresentation.keys) }
    func synchronize() { store.synchronize() }
}

/// A cloud for tests: every store made from one `Account` sees the
/// others' writes, as devices on one iCloud account do. Like the real
/// store, writes travel in batches: nothing leaves a device until it
/// synchronizes, and another device hears of a batch once, afterwards.
@MainActor
final class InMemoryCloudStore: CloudKeyValueStore {
    @MainActor
    final class Account {
        fileprivate var values: [String: Any] = [:]
        fileprivate var devices: [InMemoryCloudStore] = []
        /// False while "the network is down": batches wait for `deliver()`.
        var isReachable = true
        fileprivate var undelivered: [(InMemoryCloudStore, [(String, Any?)])] = []

        func device() -> InMemoryCloudStore {
            let device = InMemoryCloudStore(account: self)
            devices.append(device)
            return device
        }

        func deliver() {
            isReachable = true
            let waiting = undelivered
            undelivered = []
            for (device, batch) in waiting { apply(batch, from: device) }
        }

        fileprivate func apply(_ batch: [(String, Any?)], from device: InMemoryCloudStore) {
            guard !batch.isEmpty else { return }
            for (key, value) in batch { values[key] = value }
            for other in devices where other !== device {
                for (key, value) in batch { other.local[key] = value }
                other.onExternalChange?()
            }
        }
    }

    private let account: Account
    fileprivate var local: [String: Any] = [:]
    private var unsent: [(String, Any?)] = []
    var onExternalChange: (() -> Void)?

    fileprivate init(account: Account) {
        self.account = account
        local = account.values
    }

    func object(forKey key: String) -> Any? { local[key] }
    func set(_ value: Any?, forKey key: String) {
        local[key] = value
        unsent.append((key, value))
    }
    var keys: [String] { Array(local.keys) }
    func synchronize() {
        let batch = unsent
        unsent = []
        if account.isReachable { account.apply(batch, from: self) } else if !batch.isEmpty { account.undelivered.append((self, batch)) }
    }
}

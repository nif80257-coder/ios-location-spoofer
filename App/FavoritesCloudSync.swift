import Foundation

/// مزامنة المفضلة والمواقع الأخيرة عبر iCloud Key-Value Storage (NSUbiquitousKeyValueStore):
/// - تظهر على كل أجهزة نفس معرّف Apple.
/// - دمج النزاعات بحسب الأحدث: لكل عنصر طابع زمني، والحذف يترك شاهد حذف (tombstone)
///   يغلب العنصر إن كان أحدث منه.
/// - تراجع آمن: إن لم يكن iCloud متاحًا (ubiquityIdentityToken == nil) يعمل التطبيق محليًا
///   كالمعتاد بلا أخطاء، وتُستأنف المزامنة تلقائيًا عند توفره.
///
/// لا واجهة مستخدم — يعمل بهدوء في الخلفية، ويسجَّل كل شيء في Flow Logs بوسم [icloud].
final class FavoritesCloudSync {
    static let shared = FavoritesCloudSync()

    static let cloudKey = "cloud_favorites_v1"
    static let lastKnownKey = "cloud_favorites_lastknown"

    /// يُستدعى عندما يغيّر الدمج بيانات المفضلة/الأحدث محليًا — واجهة الخريطة تُحدّث قوائمها.
    var onMerged: (() -> Void)?

    private let maxTombstones = 50
    private var observer: NSObjectProtocol?
    private var syncing = false

    private init() {}

    // MARK: - الموديل (طبقة المزامنة فقط — SavedLocation لا يتغير)

    private struct CloudEntry: Codable, Equatable {
        let id: String
        let name: String
        let latitude: Double
        let longitude: Double
        var updated: Date
    }

    private struct CloudRecord: Codable {
        var saved: [CloudEntry] = []
        var recent: [CloudEntry] = []
        /// شواهد الحذف: id → وقت الحذف
        var tombstones: [String: Date] = [:]
    }

    // MARK: - الحالة

    var iCloudAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    /// تُستدعى بعد كل تغيير محلي في المفضلة.
    func noteFavoritesChanged() {
        sync()
    }

    /// تُستدعى بعد كل تغيير محلي في المواقع الأخيرة.
    func noteRecentsChanged() {
        sync()
    }

    /// مزامنة كاملة عند فتح التطبيق: تسجّل مراقب تغيّرات الأجهزة الأخرى
    /// وتستدعي onMerged عندما يغيّر الدمج البيانات المحلية.
    func syncNow(onMerged: (() -> Void)? = nil) {
        if let onMerged { self.onMerged = onMerged }
        guard iCloudAvailable else {
            DiagLog.add("[icloud] unavailable — local-only mode (favorites stay on this device)")
            return
        }
        startObserverIfNeeded()
        sync()
    }

    private func startObserverIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] _ in
            DiagLog.add("[icloud] external change from another device — merging")
            self?.sync()
        }
    }

    // MARK: - القراءة والكتابة المحلية

    private func loadLocalList(_ key: String) -> [CloudEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) else {
            return []
        }
        return decoded.map { entry in
            CloudEntry(id: entry.id.uuidString, name: entry.name, latitude: entry.latitude, longitude: entry.longitude, updated: Date(timeIntervalSince1970: 0))
        }
    }

    private func saveLocalList(_ key: String, _ entries: [CloudEntry]) {
        let locations = entries.map { entry in
            SavedLocation(id: UUID(uuidString: entry.id) ?? UUID(), name: entry.name, latitude: entry.latitude, longitude: entry.longitude)
        }
        if let encoded = try? JSONEncoder().encode(locations) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    private func saveLastKnown(saved: [CloudEntry], recent: [CloudEntry]) {
        let record = CloudRecord(saved: saved, recent: recent, tombstones: [:])
        if let encoded = try? JSONEncoder().encode(record) {
            UserDefaults.standard.set(encoded, forKey: Self.lastKnownKey)
        }
    }

    private func loadLastKnown() -> CloudRecord {
        guard let data = UserDefaults.standard.data(forKey: Self.lastKnownKey),
              let decoded = try? JSONDecoder().decode(CloudRecord.self, from: data) else {
            return CloudRecord()
        }
        return decoded
    }

    // MARK: - السحابة

    private func loadCloud() -> CloudRecord {
        let store = NSUbiquitousKeyValueStore.default
        guard let data = store.data(forKey: Self.cloudKey),
              let decoded = try? JSONDecoder().decode(CloudRecord.self, from: data) else {
            return CloudRecord()
        }
        return decoded
    }

    private func saveCloud(_ record: CloudRecord) {
        let store = NSUbiquitousKeyValueStore.default
        if let encoded = try? JSONEncoder().encode(record) {
            store.set(encoded, forKey: Self.cloudKey)
            store.synchronize()
        }
    }

    // MARK: - المزامنة الموحدة (دمج + كشف حذف + دفع)

    /// الخطوات: تحميل السحابة والمحلي → كشف الحذف بمقارنة اللقطة السابقة (شواهد بأحدث وقت)
    /// → دمج بالمعرّف حيث الأحدث يغلب وشاهد الحذف يغلب العنصر الأقدم منه
    /// → كتابة المحلي المدموج (مع إشعار الواجهة) والسحابة → حفظ اللقطة الجديدة.
    private func sync() {
        guard iCloudAvailable, !syncing else { return }
        syncing = true
        defer { syncing = false }

        var cloud = loadCloud()
        let localSaved = stampIfNeeded(loadLocalList("savedLocations"))
        let localRecent = stampIfNeeded(loadLocalList("recentLocations"))
        var tombstones = cloud.tombstones
        let lastKnown = loadLastKnown()

        // كشف الحذف المحلي: عنصر في اللقطة السابقة اختفى من القائمة الحالية → شاهد حذف بوقت الآن
        func detectDeletions(previous: [CloudEntry], current: [CloudEntry], label: String) {
            for prev in previous where !current.contains(where: { $0.id == prev.id }) {
                let now = Date()
                if let existing = tombstones[prev.id], existing >= now { continue }
                tombstones[prev.id] = now
                DiagLog.add("[icloud] \(label) deleted locally → tombstone: \(prev.name)")
            }
        }
        detectDeletions(previous: lastKnown.saved, current: localSaved, label: "favorite")
        detectDeletions(previous: lastKnown.recent, current: localRecent, label: "recent")

        // دمج بالمعرّف: الأحدث يغلب، وشاهد الحذف يغلب العنصر الأقدم منه
        func merge(local: [CloudEntry], cloud: [CloudEntry]) -> [CloudEntry] {
            var byId: [String: CloudEntry] = [:]
            for e in local { byId[e.id] = e }
            for e in cloud {
                if let existing = byId[e.id] {
                    if e.updated > existing.updated { byId[e.id] = e }
                } else {
                    byId[e.id] = e
                }
            }
            return byId.values.filter { entry in
                if let deletedAt = tombstones[entry.id], deletedAt >= entry.updated { return false }
                return true
            }.sorted { $0.updated > $1.updated }
        }

        let mergedSaved = merge(local: localSaved, cloud: cloud.saved)
        let mergedRecent = merge(local: localRecent, cloud: cloud.recent)

        // تقليم شواهد الحذف القديمة
        if tombstones.count > maxTombstones {
            tombstones = Dictionary(uniqueKeysWithValues: tombstones.sorted { $0.value > $1.value }.prefix(maxTombstones).map { ($0.key, $0.value) })
        }

        let localChanged = mergedSaved != localSaved || mergedRecent != localRecent
        if localChanged {
            saveLocalList("savedLocations", mergedSaved)
            saveLocalList("recentLocations", mergedRecent)
            DiagLog.add("[icloud] merged from cloud: saved=\(mergedSaved.count) recent=\(mergedRecent.count) — UI refresh requested")
            DispatchQueue.main.async { [weak self] in
                self?.onMerged?()
            }
        }

        saveCloud(CloudRecord(saved: mergedSaved, recent: mergedRecent, tombstones: tombstones))
        saveLastKnown(saved: mergedSaved, recent: mergedRecent)
        DiagLog.add("[icloud] synced: saved=\(mergedSaved.count) recent=\(mergedRecent.count) tombstones=\(tombstones.count)")
    }

    /// أول مزامنة: عنصر محلي بلا طابع سابق يُمنح "الآن" كي لا يغلبته نسخة سحابية قديمة.
    private func stampIfNeeded(_ entries: [CloudEntry]) -> [CloudEntry] {
        entries.map { entry in
            entry.updated == Date(timeIntervalSince1970: 0)
                ? CloudEntry(id: entry.id, name: entry.name, latitude: entry.latitude, longitude: entry.longitude, updated: Date())
                : entry
        }
    }
}

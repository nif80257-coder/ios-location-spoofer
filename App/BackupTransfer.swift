import Foundation
import UniformTypeIdentifiers

/// مستند النسخة الاحتياطية: المفضلة + المواقع الأخيرة + الملفات التعريفية في ملف JSON واحد.
struct BackupDocument: Codable {
    var version: Int = 1
    var favorites: [SavedLocation] = []
    var recents: [SavedLocation] = []
    var profiles: [SpoofProfile] = []
}

enum BackupError: LocalizedError {
    case notReadable
    case empty

    var errorDescription: String? {
        switch self {
        case .notReadable:
            return L10nTr("The file is not a valid backup — its JSON could not be read.")
        case .empty:
            return L10nTr("Nothing to import — the backup is empty.")
        }
    }
}

/// تصدير/استيراد النسخ الاحتياطي مع الدمج:
/// - المفضلة والأخيرة: المطابقة بالاسم+الإحداثيات؛ الموجود يبقى، الجديد يُضاف.
/// - الملفات التعريفية: المطابقة بالاسم؛ المستورد يغلب (أحدث يفوز).
enum BackupTransfer {

    /// يبني مستندًا من التخزين الحالي.
    static func buildDocument() -> BackupDocument {
        var document = BackupDocument()
        if let data = UserDefaults.standard.data(forKey: "savedLocations"),
           let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) {
            document.favorites = decoded
        }
        if let data = UserDefaults.standard.data(forKey: "recentLocations"),
           let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) {
            document.recents = decoded
        }
        document.profiles = SpoofProfileStore.load()
        return document
    }

    /// يكتب JSON إلى ملف مؤقت ويُعيد عنوانه (المشاركة عبر ShareLink).
    static func exportFile() -> URL? {
        let document = buildDocument()
        guard let data = try? JSONEncoder().encode(document) else { return nil }
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let name = "LocationSpoofer-Backup-\(stamp).json"
        let url = FileManager.default.temporaryDirectory.appending(path: name)
        do {
            try data.write(to: url, options: .atomic)
            DiagLog.add("[backup] exported \(document.favorites.count) favorites, \(document.recents.count) recents, \(document.profiles.count) profiles → \(name)")
            return url
        } catch {
            DiagLog.add("[backup] export write failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// يستورد من عنوان ملف مختار، يدمج، ويحفظ. يعيد سطر ملخص أو يرمي خطأ واضحًا.
    static func importMerge(from url: URL) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url),
              let document = try? JSONDecoder().decode(BackupDocument.self, from: data) else {
            DiagLog.add("[backup] import rejected: unreadable JSON at \(url.lastPathComponent)")
            throw BackupError.notReadable
        }

        var favoritesAdded = 0
        var recentsAdded = 0
        var profilesAdded = 0
        var profilesUpdated = 0

        // المفضلة: دمج بالاسم+الإحداثيات — المطابق يبقى (بلا أزمنة على المستوى المحلي)
        var favorites = readArray("savedLocations")
        for candidate in document.favorites where !favorites.contains(where: { sameLocation($0, candidate) }) {
            favorites.append(candidate)
            favoritesAdded += 1
        }
        writeArray(favorites, key: "savedLocations")

        // الأخيرة: نفس قاعدة المفضلة
        var recents = readArray("recentLocations")
        for candidate in document.recents where !recents.contains(where: { sameLocation($0, candidate) }) {
            recents.append(candidate)
            recentsAdded += 1
        }
        writeArray(recents, key: "recentLocations")

        // الملفات التعريفية: بالاسم — المستورد يغلب
        var profiles = SpoofProfileStore.load()
        for candidate in document.profiles {
            if let idx = profiles.firstIndex(where: { $0.name == candidate.name }) {
                profiles[idx] = candidate
                profilesUpdated += 1
            } else {
                profiles.append(candidate)
                profilesAdded += 1
            }
        }
        SpoofProfileStore.save(profiles)

        if favoritesAdded == 0, recentsAdded == 0, profilesAdded == 0, profilesUpdated == 0 {
            DiagLog.add("[backup] import: nothing new to merge")
            throw BackupError.empty
        }

        let summary = L10nTr("Backup imported: %1$d favorites and %2$d recents added, %3$d profiles added, %4$d profiles updated.")
        let line = String(format: summary, favoritesAdded, recentsAdded, profilesAdded, profilesUpdated)
        DiagLog.add("[backup] import merged — \(line)")
        return line
    }

    // MARK: - مساعدات

    private static func sameLocation(_ a: SavedLocation, _ b: SavedLocation) -> Bool {
        a.name == b.name
            && abs(a.latitude - b.latitude) < 1e-6
            && abs(a.longitude - b.longitude) < 1e-6
    }

    private static func readArray(_ key: String) -> [SavedLocation] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func writeArray(_ value: [SavedLocation], key: String) {
        if let encoded = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }
}

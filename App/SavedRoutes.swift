import Foundation

/// مسار محفوظ في مخطط المسار: نقطتا A/B + سرعة + نقاط خط الطريق (إن وُجدت).
/// يُخزَّن في UserDefaults.standard بجانب الملفات التعريفية (مفتاح "savedRoutes").
struct SavedRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var latA: Double
    var lonA: Double
    var latB: Double
    var lonB: Double
    var speedKmh: Double
    /// نقاط خط الطريق (مسار Apple Maps) بصيغة [lat, lon]؛ فارغ = خط مستقيم
    var waypoints: [[Double]] = []
}

enum SavedRouteStore {
    static let key = "savedRoutes"

    static func load() -> [SavedRoute] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SavedRoute].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ routes: [SavedRoute]) {
        if let encoded = try? JSONEncoder().encode(routes) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    static func add(_ route: SavedRoute) {
        var all = load()
        all.append(route)
        save(all)
        DiagLog.add("[routes] saved: \(route.name) (\(route.waypoints.count) waypoints, \(route.speedKmh) km/h)")
    }

    static func rename(_ route: SavedRoute, to name: String) {
        var all = load()
        guard let idx = all.firstIndex(where: { $0.id == route.id }) else { return }
        all[idx].name = name
        save(all)
        DiagLog.add("[routes] renamed to \(name)")
    }

    static func remove(_ route: SavedRoute) {
        var all = load()
        all.removeAll { $0.id == route.id }
        save(all)
        DiagLog.add("[routes] removed: \(route.name)")
    }
}

//
//  LocationConfiguration.swift
//  location-spoofer-tunnel
//
//  Shared configuration for location spoofing functionality
//

import Foundation

struct Coordinates {
    let latitude: Double
    let longitude: Double
}

/// 本地代理的作用范围。
/// - appleOnly: 只让 Apple 定位域名走本地代理,其他 App(包括 آمـر)的流量走物理网络,
///   系统里不会出现"代理已开启";同时不设隧道路由和隧道 DNS。
/// - all: 旧行为,全设备 HTTP(S) 走本地代理;只有这个模式能配合"沙特上游代理"改掉服务端看到的出口 IP。
enum ProxyScope: String {
    case appleOnly = "apple_only"
    case all = "all"
}

class LocationConfiguration {
    static let shared = LocationConfiguration()

    private let userDefaults: UserDefaults
    private let suiteName = "group.dev.duti.location-spoofer"

    private enum Keys {
        static let latitude = "spoofed_latitude"
        static let longitude = "spoofed_longitude"
        static let proxyScope = "proxy_scope"
        static let upstreamProxy = "proxy_upstream"
        static let movementMode = "movement_mode"
        static let routeLat1 = "movement_route_lat1"
        static let routeLon1 = "movement_route_lon1"
        static let routeLat2 = "movement_route_lat2"
        static let routeLon2 = "movement_route_lon2"
        static let routeSpeedKmh = "movement_route_speed_kmh"
        static let routeWaypoints = "movement_route_waypoints"
    }

    private init() {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fatalError("Failed to create UserDefaults with suite name: \(suiteName)")
        }
        self.userDefaults = defaults
        userDefaults.synchronize()
    }

    var currentCoordinates: Coordinates? {
        let lat = userDefaults.double(forKey: Keys.latitude)
        let lon = userDefaults.double(forKey: Keys.longitude)
        
        guard userDefaults.object(forKey: Keys.latitude) != nil,
              userDefaults.object(forKey: Keys.longitude) != nil else {
            return nil
        }
        
        return Coordinates(latitude: lat, longitude: lon)
    }

    func setCoordinates(latitude: Double, longitude: Double) {
        userDefaults.set(latitude, forKey: Keys.latitude)
        userDefaults.set(longitude, forKey: Keys.longitude)
        userDefaults.synchronize()
    }

    func clearCoordinates() {
        userDefaults.removeObject(forKey: Keys.latitude)
        userDefaults.removeObject(forKey: Keys.longitude)
        userDefaults.synchronize()
    }

    /// 代理作用范围,默认 appleOnly(隐身)。
    var proxyScope: ProxyScope {
        get {
            let raw = userDefaults.string(forKey: Keys.proxyScope) ?? ""
            return ProxyScope(rawValue: raw) ?? .appleOnly
        }
        set {
            userDefaults.set(newValue.rawValue, forKey: Keys.proxyScope)
            userDefaults.synchronize()
        }
    }

    /// 上游 HTTP 代理(沙特),格式 host:port 或 http://user:pass@host:port;空字符串 = 直连。
    var upstreamProxy: String {
        get { userDefaults.string(forKey: Keys.upstreamProxy) ?? "" }
        set {
            userDefaults.set(newValue.trimmingCharacters(in: .whitespaces), forKey: Keys.upstreamProxy)
            userDefaults.synchronize()
        }
    }

    /// نمط الحركة (0=ثابت، 1=انجراف ناعم، 2=سرعة مشي، 3=تشغيل مسار) —
    /// يقرأه محرك الحركة في النفق من App Group بجانب الإحداثيات.
    var movementMode: Int {
        get { userDefaults.integer(forKey: Keys.movementMode) }
        set {
            userDefaults.set(newValue, forKey: Keys.movementMode)
            userDefaults.synchronize()
        }
    }

    /// نقاط تشغيل المسار A→B وسرعته (كم/س) من App Group؛ nil = غير مضبوطة.
    /// تكتبها الشاشة القادمة للمخطط؛ حتى حينها يرتد المسار إلى حلقة المشي.
    var routePlayback: (lat1: Double, lon1: Double, lat2: Double, lon2: Double, speedKmh: Double)? {
        let lat1 = userDefaults.double(forKey: Keys.routeLat1)
        let lon1 = userDefaults.double(forKey: Keys.routeLon1)
        let lat2 = userDefaults.double(forKey: Keys.routeLat2)
        let lon2 = userDefaults.double(forKey: Keys.routeLon2)
        guard userDefaults.object(forKey: Keys.routeLat1) != nil,
              userDefaults.object(forKey: Keys.routeLon2) != nil,
              lat1 != 0 || lon1 != 0, lat2 != 0 || lon2 != 0 else { return nil }
        let speed = userDefaults.double(forKey: Keys.routeSpeedKmh)
        return (lat1, lon1, lat2, lon2, speed > 0 ? speed : 60)
    }

    /// نقاط مسار الطريق (خط Apple Maps) بصيغة "lat,lon;lat,lon;…" من App Group؛
    /// nil = مسار مستقيم فقط بين A/B. يكتبها مخطط المسار في التطبيق.
    var routeWaypoints: [CLLocationCoordinate2D]? {
        let raw = userDefaults.string(forKey: Keys.routeWaypoints) ?? ""
        guard !raw.isEmpty else { return nil }
        var points: [CLLocationCoordinate2D] = []
        for pair in raw.split(separator: ";") {
            let parts = pair.split(separator: ",")
            guard parts.count == 2,
                  let lat = Double(parts[0]),
                  let lon = Double(parts[1]) else { continue }
            points.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        return points.count >= 2 ? points : nil
    }

    func synchronize() {
        userDefaults.synchronize()
    }
}
//
//  MovementSimulator.swift
//  location-spoofer-tunnel
//
//  محرك الحركة داخل عملية النفق: يقرأ movement_mode من App Group بجانب الإحداثيات
//  ويحدّث الإحداثيات الفعّالة لدى Go كل نبضة عبر golocationspoofer_setcoords —
//  فتعكس /coords وIPC الموقع المتحرك دون إعادة تشغيل النفق.
//
//  - Frozen (0): بلا محرك (السلوك الحالي، نقطة ثابتة).
//  - Gentle drift (1): إزاحة عشوائية تراكمية داخل ±30 م من النقطة الأساسية،
//    نبضة جديدة كل 30-60 ثانية.
//  - Walking pace (2): ~1.4 م/ث على حلقة دائرية صغيرة (نصف قطر 50 م) حول النقطة.
//  - Route playback (3): تنقّل بين نقطتي المسار المحفوظتين بالسرعة المحفوظة،
//    مع الارتداد ذهابًا وإيابًا؛ إن غابت النقاط يرتد إلى حلقة المشي مع تسجيل السبب مرة واحدة.
//

import CoreLocation
import Foundation
import os.log

final class MovementSimulator {

    static let shared = MovementSimulator()

    private var task: Task<Void, Never>?

    /// النمط الذي بدأ به المحرك (للسجلات والتشخيص).
    private(set) var activeMode: Int = 0

    private init() {}

    // MARK: - دورة الحياة

    /// يبدأ المحرك إن كان النمط ≠ ثابت. يُستدعى بعد نجاح startProxy.
    func start(spoofer: GoLocationSpoofer) {
        stop()
        let mode = LocationConfiguration.shared.movementMode
        activeMode = mode
        guard mode > 0, let base = LocationConfiguration.shared.currentCoordinates else {
            os_log("Movement engine: mode=%ld — not started", log: OSLog.default, type: .info, mode)
            return
        }

        os_log("Movement engine started: mode=%ld base=(%.6f, %.6f)", log: OSLog.default, type: .info, mode, base.latitude, base.longitude)

        task = Task {
            var current = base
            var driftOffset = (dx: 0.0, dy: 0.0)
            var walkAngle = Double.random(in: 0..<(2 * Double.pi))
            var routeElapsed: TimeInterval = 0
            var routeDirectionBackward = false
            var warnedNoRoute = false

            while !Task.isCancelled {
                // إعادة قراءة النمط كل نبضة: بدّل ملف تعريفي النمط، يلتقطه المحرك في النبضة التالية
                let mode = LocationConfiguration.shared.movementMode

                switch mode {
                case 1:
                    // انجراف ناعم: خطوة عشوائية 3-10 م، محبوسة داخل ±30 م من الأساس
                    let angle = Double.random(in: 0..<(2 * Double.pi))
                    let step = Double.random(in: 3...10)
                    driftOffset.dx += cos(angle) * step
                    driftOffset.dy += sin(angle) * step
                    let radius = (driftOffset.dx * driftOffset.dx + driftOffset.dy * driftOffset.dy).squareRoot()
                    if radius > 30 {
                        driftOffset.dx *= 30 / radius
                        driftOffset.dy *= 30 / radius
                    }
                    current = Self.offset(base, meters: driftOffset)
                    if spoofer.isRunning() {
                        _ = spoofer.setCoords(lat: current.latitude, lon: current.longitude, enabled: true)
                    }
                    try? await Task.sleep(nanoseconds: UInt64(Double.random(in: 30...60)) * 1_000_000_000)

                case 2:
                    // سرعة مشي: 1.4 م/ث على حلقة نصف قطرها 50 م؛ نبضة كل 5 ث (7 م لكل نبضة)
                    let radius = 50.0
                    walkAngle += (1.4 * 5.0) / radius
                    current = Self.offset(base, meters: (dx: cos(walkAngle) * radius, dy: sin(walkAngle) * radius))
                    if spoofer.isRunning() {
                        _ = spoofer.setCoords(lat: current.latitude, lon: current.longitude, enabled: true)
                    }
                    try? await Task.sleep(nanoseconds: 5_000_000_000)

                case 3:
                    if let route = LocationConfiguration.shared.routePlayback {
                        routeElapsed += 5.0
                        let speedMps = route.speedKmh / 3.6

                        // مسار طريق (نقاط خط Apple Maps من المخطط) أو مستقيم A/B
                        if let waypoints = LocationConfiguration.shared.routeWaypoints {
                            var segmentEnds: [Double] = [] // المسافة التراكمية حتى نقطة k+1
                            var total = 0.0
                            for i in 0..<(waypoints.count - 1) {
                                total += Self.haversineMeters(
                                    waypoints[i].latitude, waypoints[i].longitude,
                                    waypoints[i + 1].latitude, waypoints[i + 1].longitude)
                                segmentEnds.append(total)
                            }
                            if total > 1 {
                                var p = (routeElapsed * speedMps).truncatingRemainder(dividingBy: total * 2)
                                let backward = p > total
                                if backward { p = total * 2 - p }
                                if backward && !routeDirectionBackward {
                                    os_log("Route playback: polyline reached the end, heading back", log: OSLog.default, type: .info)
                                } else if !backward && routeDirectionBackward {
                                    os_log("Route playback: polyline reached the start, heading forward", log: OSLog.default, type: .info)
                                }
                                routeDirectionBackward = backward
                                // القطعة الحالية
                                var index = 0
                                while index < segmentEnds.count - 1 && segmentEnds[index] < p { index += 1 }
                                let previous = index == 0 ? 0.0 : segmentEnds[index - 1]
                                let segmentLength = max(segmentEnds[index] - previous, 0.001)
                                let fraction = min(max((p - previous) / segmentLength, 0), 1)
                                let from = waypoints[index]
                                let to = waypoints[index + 1]
                                current = CLLocationCoordinate2D(
                                    latitude: from.latitude + (to.latitude - from.latitude) * fraction,
                                    longitude: from.longitude + (to.longitude - from.longitude) * fraction
                                )
                            } else {
                                // polyline بطول صفري: نبقِ النقطة الأولى ثابتة
                                current = waypoints[0]
                            }
                        } else {
                            // مستقيم: ارتداد A→B→A بالمسافة المقطوعة
                            let distance = Self.haversineMeters(route.lat1, route.lon1, route.lat2, route.lon2)
                            guard distance > 1 else {
                                os_log("Route playback: zero-length route — using walking loop instead", log: OSLog.default, type: .info)
                                warnedNoRoute = true
                                walkAngle += (1.4 * 5.0) / 50.0
                                current = Self.offset(base, meters: (dx: cos(walkAngle) * 50.0, dy: sin(walkAngle) * 50.0))
                                if spoofer.isRunning() {
                                    _ = spoofer.setCoords(lat: current.latitude, lon: current.longitude, enabled: true)
                                }
                                try? await Task.sleep(nanoseconds: 5_000_000_000)
                                continue
                            }
                            let fullLegs = distance * 2
                            var p = (routeElapsed * speedMps).truncatingRemainder(dividingBy: fullLegs)
                            let backward = p > distance
                            if backward { p = fullLegs - p }
                            if backward && !routeDirectionBackward {
                                os_log("Route playback: reached B, heading back to A", log: OSLog.default, type: .info)
                            } else if !backward && routeDirectionBackward {
                                os_log("Route playback: reached A, heading to B", log: OSLog.default, type: .info)
                            }
                            routeDirectionBackward = backward
                            let fraction = p / distance
                            current = CLLocationCoordinate2D(
                                latitude: route.lat1 + (route.lat2 - route.lat1) * fraction,
                                longitude: route.lon1 + (route.lon2 - route.lon1) * fraction
                            )
                        }
                        if spoofer.isRunning() {
                            _ = spoofer.setCoords(lat: current.latitude, lon: current.longitude, enabled: true)
                        }
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                    } else {
                        // نقاط A/B غير محفوظة بعد (شاشة المخطط قادمة) — حلقة المشي بديلًا
                        if !warnedNoRoute {
                            os_log("Route playback: no A/B points in App Group yet — using walking loop instead", log: OSLog.default, type: .info)
                            warnedNoRoute = true
                        }
                        walkAngle += (1.4 * 5.0) / 50.0
                        current = Self.offset(base, meters: (dx: cos(walkAngle) * 50.0, dy: sin(walkAngle) * 50.0))
                        if spoofer.isRunning() {
                            _ = spoofer.setCoords(lat: current.latitude, lon: current.longitude, enabled: true)
                        }
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                    }

                default:
                    // Frozen أو غير معروف: لا تحديث؛ انتظر وعِد للقراءة
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        activeMode = 0
    }

    // MARK: - مساعدات

    /// إزاحة نقطة بمتر عبر التحويل الخطي (دقة كافية لأمتار قليلة).
    private static func offset(_ coord: CLLocationCoordinate2D, meters: (dx: Double, dy: Double)) -> CLLocationCoordinate2D {
        let metersPerDegLat = 111_320.0
        let metersPerDegLon = 111_320.0 * cos(coord.latitude * .pi / 180)
        return CLLocationCoordinate2D(
            latitude: coord.latitude + meters.dy / metersPerDegLat,
            longitude: coord.longitude + meters.dx / metersPerDegLon
        )
    }

    /// مسافة هافرسين بالمتر بين نقطتين (لتشغيل المسار).
    private static func haversineMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}

import SwiftUI

/// تقدير تأثير البطارية للجلسة النشطة (النفق + البروكسي + المراقبات).
/// ثلاثة مستويات (منخفض/متوسط/مرتفع) محسوبة من مدة الجلسة ونمط الحركة:
/// - نمط الحركة: ثابت 0، انجراف 1، مشي 2، مسار 3.
/// - المدة: أقل من ساعة 0، 1-3 ساعات 1، أكثر من 3 ساعات 2.
/// - المجموع: 0-1 منخفض، 2-3 متوسط، 4+ مرتفع.
/// لا قياس فعلًا للبطاقة هنا — تقدير إرشادي فقط، والنصائح تفعل الحدّ.
enum BatteryImpact {

    /// مستوى التأثير المقدَّر لجلسة مفتوحة منذ `uptime` بنمط حركة `movementMode` (0-3).
    static func estimate(uptime: TimeInterval, movementMode: Int) -> Level {
        let movementWeight = max(0, min(3, movementMode))
        let uptimeWeight: Int
        switch uptime {
        case ..<3600:   uptimeWeight = 0
        case ..<(3*3600): uptimeWeight = 1
        default:        uptimeWeight = 2
        }
        let score = movementWeight + uptimeWeight
        switch score {
        case ..<2: return .low
        case ..<4: return .medium
        default:   return .high
        }
    }

    /// المستوى الحالي من الجلسة المفتوحة (إن لا جلسة مفتوحة: منخفض، لن يُعرض أصلًا).
    static func current() -> Level {
        let uptime = SpoofSessionLog.shared.openSession.map { Date().timeIntervalSince($0.start) } ?? 0
        return estimate(uptime: uptime, movementMode: LocationConfiguration.shared.movementMode)
    }

    enum Level {
        case low, medium, high

        var label: String {
            switch self {
            case .low:    return L10nTr("Battery impact: Low")
            case .medium: return L10nTr("Battery impact: Medium")
            case .high:   return L10nTr("Battery impact: High")
            }
        }

        var iconName: String {
            switch self {
            case .low:    return "battery.100percent.bolt"
            case .medium: return "battery.50percent"
            case .high:   return "battery.25percent"
            }
        }

        var color: Color {
            switch self {
            case .low:    return .green
            case .medium: return .yellow
            case .high:   return .orange
            }
        }

        /// نصيحة لتقليل التأثير — تتفعّل بقدر ارتفاع المستوى.
        var tip: String {
            switch self {
            case .low:
                return L10nTr("Minimal overhead from the tunnel and proxy — nothing to change.")
            case .medium:
                return L10nTr("Reduce it: set Movement mode to Frozen in the location sheet.")
            case .high:
                return L10nTr("Reduce it: set Movement mode to Frozen, and turn off the leaving-area alert and the proxy health checks while you stay put.")
            }
        }
    }
}

/// صف مؤشر البطارية في تذييل بطاقة الحالة (يُعرض فقط أثناء نشاط التزييف).
/// يعيد الحساب كل دقيقة لأن المدة تتغير مع الوقت.
struct BatteryImpactFooter: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let level = BatteryImpact.estimate(
                uptime: SpoofSessionLog.shared.openSession.map { context.date.timeIntervalSince($0.start) } ?? 0,
                movementMode: LocationConfiguration.shared.movementMode
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: level.iconName)
                        .foregroundColor(level.color)
                    Text(level.label)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                Text(level.tip)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }
}

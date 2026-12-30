import SwiftUI

/// الجولة الإرشادية (Guided tour): شاشة كاملة بصفحات تشرح الميزات الرئيسية بالترتيب.
/// تظهر مرة واحدة بعد إتمام الإعداد الأول (مفتاح "guidedTourSeen_v1")
/// ويمكن إعادة تشغيلها من مركز المساعدة أو الإعدادات.
enum GuidedTour {
    static let seenKey = "guidedTourSeen_v1"

    static var hasSeenTour: Bool {
        UserDefaults.standard.bool(forKey: seenKey)
    }

    static func markSeen() {
        UserDefaults.standard.set(true, forKey: seenKey)
        DiagLog.add("[tour] guided tour completed")
    }
}

struct GuidedTourView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip") { finish() }
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .opacity(page == TourPage.allCases.count - 1 ? 0 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            TabView(selection: $page) {
                ForEach(TourPage.allCases) { pageCase in
                    TourPageView(page: pageCase)
                        .tag(pageCase.rawValue)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))

            Button(action: next) {
                Text(page == TourPage.allCases.count - 1 ? "Get Started" : "Next")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.accentColor)
                    .foregroundColor(.white)
                    .cornerRadius(12)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 16)
        }
        .background(Color(.systemBackground))
    }

    private func next() {
        if page == TourPage.allCases.count - 1 {
            finish()
        } else {
            withAnimation { page += 1 }
        }
    }

    private func finish() {
        GuidedTour.markSeen()
        dismiss()
    }
}

// MARK: - صفحات الجولة

private enum TourPage: Int, CaseIterable, Identifiable {
    case welcome = 0
    case pickPlace
    case trustVerify
    case proxy
    case tools

    var id: Int { rawValue }

    var icon: String {
        switch self {
        case .welcome: return "location.fill.viewfinder"
        case .pickPlace: return "mappin.circle.fill"
        case .trustVerify: return "checkmark.shield.fill"
        case .proxy: return "arrow.left.arrow.right.circle.fill"
        case .tools: return "square.grid.2x2.fill"
        }
    }

    var title: String {
        switch self {
        case .welcome: return "Quick tour"
        case .pickPlace: return "Pick a place"
        case .trustVerify: return "Trust & verify"
        case .proxy: return "Saudi proxy"
        case .tools: return "More on the home screen"
        }
    }

    var intro: String {
        switch self {
        case .welcome:
            return "How Location Spoofer works, in five short pages. You can skip anytime and find everything later in Help."
        case .pickPlace:
            return "Choose where you want to appear to be, then tap the Start Spoofing button on the map card."
        case .trustVerify:
            return "After starting, the verification sheet checks that iOS accepts our certificate. If the trust switch is off, the interception card on the map turns orange and can take you straight to the trust settings."
        case .proxy:
            return "For Saudi apps like آمـر and trasol, add a Saudi proxy in Settings > Go Proxy. The card shows live status and latency, and the pool can hold several proxies and switch automatically."
        case .tools:
            return "Everything else lives on the map home and in Settings — and you never have to open the app at all."
        }
    }

    var bullets: [String] {
        switch self {
        case .pickPlace:
            return [
                "Search bar with Saudi city presets (Riyadh, Jeddah, Makkah…)",
                "Saved favorites and recent locations",
                "Type coordinates manually",
                "Profiles keep a place and its proxy together"
            ]
        case .trustVerify:
            return [
                "Green card = trusted and working",
                "Orange card = enable Location Spoofer CA in Settings > General > About > Certificate Trust Settings",
                "Re-run the test from the interception card whenever you want"
            ]
        case .proxy:
            return [
                "Private Saudi phone (Tailscale) button fills a working proxy",
                "Latency color: green under 300 ms, yellow under 800 ms",
                "Pool rows: enable, reorder, delete — auto-failover is built in"
            ]
        case .tools:
            return [
                "History: every session with a map and weekly summary",
                "Profiles: save and apply a full setup in one tap",
                "Leaving-area alert in Settings warns if you drift 50 km away",
                "Home Screen widget and Live Activity start or stop spoofing without opening the app"
            ]
        default:
            return []
        }
    }
}

private struct TourPageView: View {
    let page: TourPage

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 8)

                Image(systemName: page.icon)
                    .font(.system(size: 64))
                    .foregroundColor(.accentColor)
                    .padding(.top, 12)

                Text(page.title)
                    .font(.title).fontWeight(.bold)
                    .multilineTextAlignment(.center)

                Text(page.intro)
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                if !page.bullets.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(page.bullets, id: \.self) { bullet in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundColor(.accentColor)
                                    .padding(.top, 2)
                                Text(bullet)
                                    .font(.subheadline)
                            }
                        }
                    }
                    .padding(.horizontal, 40)
                }

                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

import SwiftUI
import UIKit

/// مركز المساعدة: دليل سريع، أسئلة شائعة، خطوات استكشاف أخطاء، ومسرد مصطلحات.
/// يمكن الوصول إليه من الإعدادات، ومنه يعاد تشغيل الجولة الإرشادية.
struct HelpCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showTour = false
    @State private var expandedFAQ: Set<Int> = []

    var body: some View {
        List {
            quickStartSection
            faqSection
            troubleshootingSection
            glossarySection
        }
        .navigationTitle("Help Center")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showTour) {
            GuidedTourView()
        }
    }

    // MARK: - دليل سريع

    private var quickStartSection: some View {
        Section(header: Text("Quick start"), footer: Text("Finished setup already? These steps recap what you did.")) {
            Label("Start with First Setup: authorize the VPN, install the certificate, then trust it in Settings > General > About > Certificate Trust Settings.", systemImage: "1.circle")
            Label("Pick a place on the map home — search, a city preset, a favorite, or manual coordinates — and tap Start Spoofing.", systemImage: "2.circle")
            Label("Wait for the verification sheet to pass, so you know the device reports the new location.", systemImage: "3.circle")
            Label("Open the attendance app (آمـر or trasol) fresh and confirm it shows the spoofed place.", systemImage: "4.circle")
            Button(action: { showTour = true }) {
                Label("Replay guided tour", systemImage: "play.circle")
                    .foregroundColor(.accentColor)
            }
        }
    }

    // MARK: - الأسئلة الشائعة

    private var faqSection: some View {
        Section(header: Text("Common questions")) {
            ForEach(FAQEntry.allCases) { entry in
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expandedFAQ.contains(entry.rawValue) },
                        set: { newValue in
                            if newValue {
                                expandedFAQ.insert(entry.rawValue)
                            } else {
                                expandedFAQ.remove(entry.rawValue)
                            }
                        }
                    )
                ) {
                    Text(entry.answer)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                } label: {
                    Text(entry.question)
                        .font(.subheadline)
                }
            }
        }
    }

    // MARK: - استكشاف الأخطاء

    private var troubleshootingSection: some View {
        Section(header: Text("Troubleshooting"),
                footer: Text("If nothing above helps, send the diagnostics from Settings > Diagnostics (Copy or PDF) together with what the interception card says.")) {
            Button(action: { InterceptionStatus.openTrustSettings() }) {
                Label("Open Certificate Trust Settings", systemImage: "hand.raised.fill")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Spoofing stuck or the tunnel fails?")
                    .font(.subheadline)
                Text("① Stop spoofing, then start it again — the retry wrappers try three times.\n② Toggle the VPN off and on in system Settings.\n③ Check the Go Proxy card: red latency or Down means the upstream is unreachable.\n④ Check Settings > Network: auto-reconnect should be ON while moving between Wi-Fi and cellular.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Verification keeps failing?")
                    .font(.subheadline)
                Text("① The interception card must be green (trusted & working). If orange, enable the trust switch.\n② If it says not intercepting, the VPN may be connected without the tunnel — restart the tunnel from the map card.\n③ Proxy Scope \"Apple location only\" is enough for attendance apps; \"All traffic\" needs a working upstream for everything else.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - مسرد المصطلحات

    private var glossarySection: some View {
        Section(header: Text("Glossary"), footer: Text("Words that show up on the map home and in Settings.")) {
            glossaryRow(term: "Go Proxy", definition: "The relay inside the tunnel that forwards Apple location requests through a Saudi proxy and rewrites the location.")
            glossaryRow(term: "Proxy Scope", definition: "Apple location only spoofs just the location services traffic. All traffic routes everything through the upstream proxy — heavier, rarely needed.")
            glossaryRow(term: "Upstream proxy", definition: "The external HTTP proxy the tunnel connects through, usually a Saudi one. Empty means direct connection.")
            glossaryRow(term: "Geo-fence alert", definition: "A local notification when your real position drifts more than 50 km from the spoofed point while spoofing is active.")
            glossaryRow(term: "Interception", definition: "Whether iOS actually accepts our certificate for Apple location traffic — what the verification test measures.")
        }
    }

    private func glossaryRow(term: String, definition: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(term)
                .font(.subheadline)
                .fontWeight(.semibold)
            Text(definition)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - الأسئلة الشائعة (المحتوى)

private enum FAQEntry: Int, CaseIterable, Identifiable {
    case vpnProfile = 0
    case trustCert
    case appShowsRealLocation
    case proxyDown
    case profileInstall
    case abroad
    case realLocation

    var id: Int { rawValue }

    var question: String {
        switch self {
        case .vpnProfile:
            return "Why does the app need a VPN profile?"
        case .trustCert:
            return "Why must I trust the certificate manually?"
        case .appShowsRealLocation:
            return "Spoofing is on, but the app still shows my real location."
        case .proxyDown:
            return "The proxy shows Down, or the app fails to reach trasol."
        case .profileInstall:
            return "I can't install the certificate profile."
        case .abroad:
            return "Does it work from outside Saudi Arabia?"
        case .realLocation:
            return "Will my real location change?"
        }
    }

    var answer: String {
        switch self {
        case .vpnProfile:
            return "iOS only lets a VPN tunnel rewrite network traffic. The tunnel intercepts Apple's location requests and changes the coordinates in the replies — that is the whole trick, and it needs the VPN permission once during setup."
        case .trustCert:
            return "The tunnel re-signs Apple's traffic with the Location Spoofer CA that ships inside the app. iOS refuses to accept any certificate you did not explicitly enable in Settings > General > About > Certificate Trust Settings — a one-time switch per device."
        case .appShowsRealLocation:
            return "① Check the interception card is green.\n② Close and reopen the attendance app completely — it may cache the location from before spoofing started.\n③ Sign out and sign back in to the attendance app so it refreshes its session data.\n④ If the app falls back to cell-tower data, keep the proxy scope on Apple location only and make sure the proxy is actually in Saudi Arabia."
        case .proxyDown:
            return "① Test the proxy with the button on the Go Proxy card and check the latency color.\n② Add more than one proxy to the pool — the tunnel fails over automatically after two failures.\n③ If you run your own phone in Saudi Arabia as the proxy, the Tailscale address (100.x.y.z:8080) is the stable way to reach it from abroad.\n④ Re-run the verification test after switching proxies."
        case .profileInstall:
            return "Tap Share Certificate Profile in First Setup, choose Save to Files, then open Settings > General > VPN & Device Management, tap the downloaded profile and confirm Install. If it still refuses, export the diagnostics PDF and check that the app generated the profile at all."
        case .abroad:
            return "Yes — that is the design goal. The spoofed coordinates are yours to choose, and the Saudi proxy keeps the traffic appearing to originate in Saudi Arabia. Your physical location only affects how stable the connection is."
        case .realLocation:
            return "No. While spoofing is active only Apple location traffic is modified, and stopping spoofing returns your real location (restart Location Services once if the system needs a nudge). The optional leaving-area alert warns you when your real position drifts far from the spoofed point."
        }
    }
}

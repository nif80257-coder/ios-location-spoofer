import SwiftUI

/// ملف تعريف تزييف: يجمّع إعدادًا كاملًا — موقع + بروكسي + نطاق + نمط حركة —
/// ليُبدَّل بلمسة واحدة من الخريطة (مثل "Office" و"Home" و"Jeddah trip").
/// يُخزَّن محليًا في UserDefaults.standard (مصفوفة JSON) ويُدار من شاشة مخصصة.
struct SpoofProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var locationName: String
    var latitude: Double
    var longitude: Double
    /// سطر البروكسي الشمالي ("" = مباشر بلا بروكسي)
    var proxy: String
    /// ProxyScope.rawValue
    var scopeRaw: String
    /// نمط الحركة: 0=ثابت 1=انجراف 2=مشٍ 3=مسار
    var movementMode: Int

    var scope: ProxyScope {
        ProxyScope(rawValue: scopeRaw) ?? .appleOnly
    }
}

/// مخزن الملفات التعريفية (JSON في UserDefaults).
enum SpoofProfileStore {
    static let key = "spoofProfiles"

    static func load() -> [SpoofProfile] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SpoofProfile].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ profiles: [SpoofProfile]) {
        if let encoded = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }
}

/// شاشة إدارة الملفات التعريفية: إضافة من الإعدادات الحالية، تعديل، حذف.
struct SpoofProfilesEditorView: View {
    @Binding var profiles: [SpoofProfile]
    /// يلتقط الإعداد الحالي (الموقع المحدد + البروكسي + النطاق + نمط الحركة) كملف جديد.
    var captureCurrent: () -> SpoofProfile
    var onApply: (SpoofProfile) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editing: SpoofProfile? = nil
    @State private var showEditSheet = false

    private let movementLabels = ["Frozen", "Gentle drift", "Walking pace", "Route playback"]

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button(action: addFromCurrent) {
                        HStack {
                            Image(systemName: "plus.circle.fill")
                                .foregroundColor(.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Save current settings as profile")
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Text(captureHint)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }

                Section("Profiles") {
                    if profiles.isEmpty {
                        Text("No profiles yet — add one from your current settings")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(profiles) { profile in
                            Button(action: { startEdit(profile) }) {
                                profileRow(profile)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { indexSet in
                            profiles.remove(atOffsets: indexSet)
                            SpoofProfileStore.save(profiles)
                            DiagLog.add("[profiles] deleted — \(profiles.count) remaining")
                        }
                    }
                }
            }
            .navigationTitle("Profiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showEditSheet) {
                if let editing {
                    ProfileEditView(draft: editing) { saved in
                        if let idx = profiles.firstIndex(where: { $0.id == saved.id }) {
                            profiles[idx] = saved
                        } else {
                            profiles.insert(saved, at: 0)
                        }
                        SpoofProfileStore.save(profiles)
                        DiagLog.add("[profiles] saved: \(saved.name)")
                        showEditSheet = false
                    }
                }
            }
        }
    }

    private var captureHint: String {
        let current = captureCurrent()
        return "Location: \(current.locationName) · Proxy: \(current.proxy.isEmpty ? "direct" : current.proxy) · \(current.scope == .appleOnly ? "Apple only" : "All traffic") · \(movementLabels[min(current.movementMode, 3)])"
    }

    private func profileRow(_ profile: SpoofProfile) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(profile.name)
                .font(.body)
                .fontWeight(.medium)
            Text("\(profile.locationName) · \(profile.proxy.isEmpty ? "Direct" : profile.proxy) · \(profile.scope == .appleOnly ? "Apple only" : "All traffic") · \(movementLabels[min(profile.movementMode, 3)])")
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(2)
        }
    }

    private func addFromCurrent() {
        let profile = captureCurrent()
        profiles.insert(profile, at: 0)
        SpoofProfileStore.save(profiles)
        DiagLog.add("[profiles] added from current settings: \(profile.name)")
    }

    private func startEdit(_ profile: SpoofProfile) {
        editing = profile
        showEditSheet = true
    }
}

/// نموذج تعديل ملف تعريف: الاسم، الموقع، البروكسي، النطاق، نمط الحركة.
struct ProfileEditView: View {
    @State var draft: SpoofProfile
    var onSave: (SpoofProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    private let movementLabels = ["Frozen", "Gentle drift", "Walking pace", "Route playback"]

    var body: some View {
        NavigationView {
            Form {
                Section("Profile") {
                    TextField("Name", text: $draft.name)
                }
                Section("Location") {
                    TextField("Location name", text: $draft.locationName)
                    HStack {
                        Text("Latitude")
                        Spacer()
                        TextField("Latitude", text: Binding(
                            get: { String(format: "%.6f", draft.latitude) },
                            set: { draft.latitude = Double($0.replacing(",", with: ".")) ?? draft.latitude }
                        ))
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Longitude")
                        Spacer()
                        TextField("Longitude", text: Binding(
                            get: { String(format: "%.6f", draft.longitude) },
                            set: { draft.longitude = Double($0.replacing(",", with: ".")) ?? draft.longitude }
                        ))
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                    }
                }
                Section("Network") {
                    TextField("Proxy (empty = direct)", text: $draft.proxy)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("Scope", selection: $draft.scopeRaw) {
                        Text("Apple location only (stealth)").tag(ProxyScope.appleOnly.rawValue)
                        Text("All traffic (legacy)").tag(ProxyScope.all.rawValue)
                    }
                }
                Section("Movement") {
                    Picker("Movement mode", selection: $draft.movementMode) {
                        ForEach(0..<4, id: \.self) { idx in
                            Text(movementLabels[idx]).tag(idx)
                        }
                    }
                }
                Section {
                    Button(action: save) {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Save Profile")
                        }
                        .foregroundColor(.purple)
                    }
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func save() {
        var trimmed = draft
        trimmed.name = draft.name.trimmingCharacters(in: .whitespaces)
        if trimmed.name.isEmpty { trimmed.name = "Profile" }
        trimmed.proxy = draft.proxy.trimmingCharacters(in: .whitespaces)
        onSave(trimmed)
        dismiss()
    }
}

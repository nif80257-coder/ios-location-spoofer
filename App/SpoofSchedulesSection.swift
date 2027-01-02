import SwiftUI

/// قسم الجدولة في الإعدادات: صفوف الجداول المفعّلة (ملف تعريف + بدء/إيقاف + أيام)
/// مع مفتاح تفعيل لكل صف، وزر إضافة، وأقرب حدثين قادمين.
struct SpoofSchedulesSection: View {
    @State private var schedules: [SpoofSchedule] = SpoofScheduleStore.load()
    @State private var editingSchedule: SpoofSchedule? = nil
    @State private var showEditor = false
    @ObservedObject private var scheduler = SpoofScheduler.shared

    var body: some View {
        Section(header: Text("Schedule"),
                footer: footerText) {
            ForEach(schedules) { schedule in
                Button(action: { editingSchedule = schedule; showEditor = true }) {
                    scheduleRow(schedule)
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        SpoofScheduleStore.remove(schedule)
                        schedules = SpoofScheduleStore.load()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            .onDelete { indexSet in
                var all = SpoofScheduleStore.load()
                for index in indexSet where index < all.count {
                    SpoofScheduleStore.remove(all[index])
                }
                schedules = SpoofScheduleStore.load()
            }

            Button(action: {
                editingSchedule = nil
                showEditor = true
            }) {
                Label("Add schedule", systemImage: "plus.circle")
            }
        }
        .sheet(isPresented: $showEditor) {
            SpoofScheduleEditView(existing: editingSchedule) {
                schedules = SpoofScheduleStore.load()
            }
        }
    }

    private var footerText: String {
        let (start, stop) = scheduler.nextEvents(schedules: schedules)
        var parts: [String] = []
        if let start {
            parts.append(L10nTr("Next start") + ": " + start.formatted(date: .abbreviated, time: .shortened))
        }
        if let stop {
            parts.append(L10nTr("Next stop") + ": " + stop.formatted(date: .abbreviated, time: .shortened))
        }
        if parts.isEmpty {
            return L10nTr("No enabled schedules. Each row auto-starts its profile at the start time and stops spoofing at the stop time.")
        }
        return parts.joined(separator: " · ")
    }

    private func scheduleRow(_ schedule: SpoofSchedule) -> some View {
        HStack(spacing: 10) {
            Image(systemName: schedule.effectiveKind == .route ? "map" : "clock.badge.play")
                .foregroundColor(schedule.enabled ? .accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(rowTitle(schedule))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(SpoofSchedule.timeText(schedule.startMinutes) + " → " + SpoofSchedule.timeText(schedule.stopMinutes)
                        + " · " + weekdayText(schedule.weekdays))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { schedule.enabled },
                set: { newValue in
                    SpoofScheduleStore.setEnabled(newValue, for: schedule)
                    schedules = SpoofScheduleStore.load()
                }
            ))
            .labelsHidden()
        }
        .opacity(schedule.enabled ? 1 : 0.5)
    }

    /// عنوان الصف: اسم الملف التعريفي أو «المسار: اسم» بحسب نوع الهدف.
    private func rowTitle(_ schedule: SpoofSchedule) -> String {
        switch schedule.effectiveKind {
        case .route:
            return L10nTr("Route") + ": " + (SpoofScheduleStore.route(for: schedule)?.name ?? L10nTr("Missing route"))
        case .profile:
            return SpoofScheduleStore.profile(for: schedule)?.name ?? L10nTr("Missing profile")
        }
    }

    /// أيام الأسبوع المختصرة بترتيب تقويم الجهاز (1=الأحد).
    private func weekdayText(_ weekdays: Set<Int>) -> String {
        let symbols = Calendar.current.veryShortWeekdaySymbols // 0=الأحد → weekday 1
        guard !weekdays.isEmpty else { return L10nTr("No days") }
        return weekdays.sorted()
            .compactMap { $0 >= 1 && $0 <= 7 ? symbols[$0 - 1] : nil }
            .joined(separator: " ")
    }
}

/// محرّر جدول: ملف تعريف + وقتا بدء/إيقاف + أيام الأسبوع. صف جديد أو تعديل.
struct SpoofScheduleEditView: View {
    let existing: SpoofSchedule?
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [SpoofProfile] = SpoofProfileStore.load()
    @State private var selectedProfileID: UUID = SpoofProfileStore.load().first?.id ?? UUID()
    @State private var routes: [SavedRoute] = SavedRouteStore.load()
    @State private var selectedRouteID: UUID = SavedRouteStore.load().first?.id ?? UUID()
    @State private var targetKind: ScheduleKind = .profile
    @State private var startMinutes: Int = 8 * 60
    @State private var stopMinutes: Int = 17 * 60
    @State private var weekdays: Set<Int> = Set(2...6) // الإثنين-الجمعة
    @State private var enabled: Bool = true

    var body: some View {
        NavigationView {
            Form {
                Section("Target") {
                    Picker("Target", selection: $targetKind) {
                        Text("Profile").tag(ScheduleKind.profile)
                        Text("Route").tag(ScheduleKind.route)
                    }
                    .pickerStyle(.segmented)
                    if targetKind == .profile {
                        Picker("Profile", selection: $selectedProfileID) {
                            ForEach(profiles) { profile in
                                Text(profile.name).tag(profile.id)
                            }
                        }
                    } else {
                        Picker("Route", selection: $selectedRouteID) {
                            ForEach(routes) { route in
                                Text(route.name).tag(route.id)
                            }
                        }
                        if routes.isEmpty {
                            Text("No saved routes yet — save one in the route planner first.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section("Daily window") {
                    timePicker(title: "Start time", minutes: Binding(
                        get: { startMinutes },
                        set: { startMinutes = $0 }
                    ))
                    timePicker(title: "Stop time", minutes: Binding(
                        get: { stopMinutes },
                        set: { stopMinutes = $0 }
                    ))
                    if stopMinutes <= startMinutes {
                        Text("Stop time at or before start crosses midnight — the window runs overnight.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("Weekdays"),
                        footer: Text("Local notifications carry the actions even after the app is killed — tap a notification to apply it.")) {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { index in
                            let weekday = index + 1
                            weekdayChip(index: index, weekday: weekday)
                        }
                    }
                    Toggle(isOn: $enabled) {
                        Label("Enabled", systemImage: "power")
                    }
                }
            }
            .navigationTitle(existing == nil ? Text("Add schedule") : Text("Edit schedule"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") { save() }
                        .disabled(profiles.isEmpty || (targetKind == .route && routes.isEmpty))
                }
            }
        }
        .onAppear {
            if let existing {
                targetKind = existing.effectiveKind
                selectedProfileID = existing.profileID
                selectedRouteID = existing.routeID ?? SavedRouteStore.load().first?.id ?? UUID()
                startMinutes = existing.startMinutes
                stopMinutes = existing.stopMinutes
                weekdays = existing.weekdays
                enabled = existing.enabled
            }
        }
    }

    private func timePicker(title: String, minutes: Binding<Int>) -> some View {
        // DatePicker بحقل ساعة-دقيقة: نحوّل الدقائق إلى تاريخ اليوم نفسه
        DatePicker(
            L10nTr(title),
            selection: Binding(
                get: {
                    Calendar.current.date(byAdding: .minute, value: minutes.wrappedValue, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                },
                set: { newDate in
                    let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                    minutes.wrappedValue = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                }
            ),
            displayedComponents: .hourAndMinute
        )
    }

    private func weekdayChip(index: Int, weekday: Int) -> some View {
        let symbol = Calendar.current.veryShortWeekdaySymbols[index]
        let isSelected = weekdays.contains(weekday)
        return Button(action: {
            if isSelected {
                weekdays.remove(weekday)
            } else {
                weekdays.insert(weekday)
            }
        }) {
            Text(symbol)
                .font(.caption)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(isSelected ? Color.accentColor.opacity(0.18) : Color(.systemGray6))
                .foregroundColor(isSelected ? .accentColor : .secondary)
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }

    private func save() {
        var schedule = existing ?? SpoofSchedule(
            profileID: selectedProfileID,
            startMinutes: startMinutes,
            stopMinutes: stopMinutes,
            weekdays: weekdays,
            enabled: enabled
        )
        schedule.profileID = selectedProfileID
        schedule.kind = targetKind
        schedule.routeID = targetKind == .route ? selectedRouteID : nil
        schedule.startMinutes = startMinutes
        schedule.stopMinutes = stopMinutes
        schedule.weekdays = weekdays
        schedule.enabled = enabled
        if existing == nil {
            SpoofScheduleStore.add(schedule)
        } else {
            SpoofScheduleStore.update(schedule)
        }
        // أول جدول: اطلب إذن الإشعارات إن لم يُمنح
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                DiagLog.add("[schedule] notification permission error: \(error.localizedDescription)")
            } else if !granted {
                DiagLog.add("[schedule] notification permission denied — schedules run only while the app is open")
            }
            DispatchQueue.main.async {
                SpoofScheduler.shared.syncNotifications(SpoofScheduleStore.load())
            }
        }
        onSaved()
        dismiss()
    }
}

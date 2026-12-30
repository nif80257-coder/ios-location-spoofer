//
//  location_spooferApp.swift
//  location-spoofer
//
//  Location spoofing app for iOS using VPN tunnel
//

import SwiftUI

@main
struct location_spooferApp: App {
    init() {
        // مفوّض إشعارات النظام: نقر إشعار جدولة بعد قتل التطبيق ينفّذ الإجراء عند الفتح
        SpoofNotificationCenterDelegate.install()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

//
//  MeetingDetector.swift
//  Eppur
//
//  Erkennt laufende Meetings: Eine Meeting-App (Zoom, Teams, …) hält das Mikrofon.
//  Core Audio meldet je Prozess, ob er gerade Eingang liest (macOS 14.2+).
//

import CoreAudio
import Foundation

final class MeetingDetector {
    /// Bundle-ID-Präfix → Anzeigename. Präfix, weil Ton oft über Helper-Prozesse läuft.
    static let apps: [(prefix: String, name: String)] = [
        ("us.zoom.", "Zoom"),
        ("com.microsoft.teams", "Teams"),
        ("com.cisco.webex", "Webex"),
        ("com.webex.", "Webex"),
        ("com.apple.FaceTime", "FaceTime"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.hnc.Discord", "Discord"),
        ("net.whatsapp.WhatsApp", "WhatsApp"),
        ("com.google.Chrome", "Browser"),
        ("com.apple.Safari", "Browser"),
        ("com.apple.WebKit", "Browser"),
        ("company.thebrowser.", "Browser"),
        ("com.microsoft.edgemac", "Browser"),
        ("org.mozilla.firefox", "Browser"),
        ("com.brave.Browser", "Browser"),
    ]

    var onStart: ((String) -> Void)?
    var onEnd: (() -> Void)?
    /// Abfrage aus, wenn false (Einstellung).
    var isEnabled: () -> Bool = { true }

    private(set) var activeApp: String?
    private var timer: Timer?
    private var seenSince: Date?
    private var goneSince: Date?

    /// Ein Meeting beginnt nach 4 s Mikrofon-Nutzung und endet 15 s nach der letzten.
    /// Die Pause schützt vor Lücken, z. B. beim Wechsel des Mikrofons.
    private let startDelay: TimeInterval = 4
    private let endDelay: TimeInterval = 15

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        guard isEnabled() else {
            seenSince = nil
            // Erkennung ausgeschaltet während eines Meetings: wie Meeting-Ende behandeln.
            if activeApp != nil {
                Diagnostics.log("Meeting-Erkennung ausgeschaltet")
                activeApp = nil
                goneSince = nil
                onEnd?()
            }
            return
        }
        let app = Self.meetingAppUsingMicrophone()
        let now = Date()
        if let activeApp {
            if app != nil {
                goneSince = nil
            } else if let since = goneSince {
                if now.timeIntervalSince(since) >= endDelay {
                    Diagnostics.log("Meeting beendet (\(activeApp))")
                    self.activeApp = nil
                    goneSince = nil
                    onEnd?()
                }
            } else {
                goneSince = now
            }
        } else if let app {
            if let since = seenSince, now.timeIntervalSince(since) >= startDelay {
                Diagnostics.log("Meeting erkannt (\(app))")
                activeApp = app
                seenSince = nil
                goneSince = nil
                onStart?(app)
            } else if seenSince == nil {
                seenSince = now
            }
        } else {
            seenSince = nil
        }
    }

    /// Erstes Meeting-Programm, das gerade Mikrofon-Eingang liest; eigene Prozesse zählen nicht.
    static func meetingAppUsingMicrophone() -> String? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for process in processObjects() where isRunningInput(process) {
            guard let bundleID = bundleID(of: process), pid(of: process) != ownPID else { continue }
            if let match = apps.first(where: { bundleID.hasPrefix($0.prefix) }) { return match.name }
        }
        return nil
    }

    // MARK: - Core Audio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func isRunningInput(_ process: AudioObjectID) -> Bool {
        var addr = address(kAudioProcessPropertyIsRunningInput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &addr, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func pid(of process: AudioObjectID) -> pid_t {
        var addr = address(kAudioProcessPropertyPID)
        var value: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        _ = AudioObjectGetPropertyData(process, &addr, 0, nil, &size, &value)
        return value
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        var addr = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &addr, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue() as String?, !string.isEmpty else { return nil }
        return string
    }
}

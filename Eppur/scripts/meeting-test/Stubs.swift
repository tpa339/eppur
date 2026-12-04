// Ersatz für App-Typen, die MeetingAudio.swift nutzt (nur für den Test).
import Foundation

enum Diagnostics {
    static func log(_ message: String) { print(message) }
}

enum AudioRecorder {
    enum RecorderError: Error { case noInput }
}

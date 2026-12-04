//
//  MeetingPrompt.swift
//  Eppur
//
//  Kleine Karte oben rechts: „Meeting erkannt – mitschreiben?“ mit Ja / Nein.
//  Ohne Antwort verschwindet sie nach 60 s; dann wird nichts aufgenommen.
//

import AppKit
import SwiftUI

final class MeetingPromptController {
    private var panel: NSPanel?
    private var timeout: Task<Void, Never>?

    func show(app: String, answer: @escaping (Bool) -> Void) {
        hide()
        let view = MeetingPromptView(app: app) { [weak self] accepted in
            self?.hide()
            answer(accepted)
        }
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        guard let screen = NSScreen.main else { return }
        let frame = NSRect(
            x: screen.visibleFrame.maxX - size.width - 16,
            y: screen.visibleFrame.maxY - size.height - 12,
            width: size.width, height: size.height)
        let panel = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.canHide = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        timeout?.cancel()
        timeout = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct MeetingPromptView: View {
    let app: String
    let answer: (Bool) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "person.2.wave.2.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Meeting erkannt\(app == "Browser" ? " im Browser" : " in \(app)")")
                    .font(.headline)
                Text("Mitschreiben? Ich und Gegenüber getrennt.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Nein") { answer(false) }
                .controlSize(.large)
            Button("Ja") { answer(true) }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }
}

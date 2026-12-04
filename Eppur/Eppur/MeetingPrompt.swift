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
        HStack(spacing: 14) {
            Image(systemName: "person.2.wave.2.fill")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Meeting erkannt\(app == "Browser" ? " im Browser" : " in \(app)")")
                    .font(.system(size: 14, weight: .semibold))
                Text("Mitschreiben? Ich und Gegenüber getrennt.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            Spacer(minLength: 28)
            HStack(spacing: 8) {
                Button("Nein") { answer(false) }
                    .buttonStyle(PromptButtonStyle(prominent: false))
                Button("Ja") { answer(true) }
                    .buttonStyle(PromptButtonStyle(prominent: true))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 16)
        .padding(.vertical, 14)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator))
    }
}

/// Eigene Form: Das Panel wird nie aktiv, Systemknöpfe blieben sonst grau.
private struct PromptButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .frame(minWidth: 52)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.1)),
                in: Capsule(style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule(style: .continuous))
    }
}

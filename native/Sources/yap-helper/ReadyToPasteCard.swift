import AppKit
import SwiftUI

/// The card in the corner after a take alo could not paste itself: the words are on the clipboard,
/// and the user pastes them where they want them. It goes when something else is copied, since what
/// it says is then no longer true.
final class ReadyToPasteCard {
    static let patience: TimeInterval = 8

    private let pasteboard: NSPasteboard
    private var panel: NSPanel?
    private var watch: Timer?
    private var changeCount = 0
    private var remaining: TimeInterval = 0
    private var isHovered = false

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    /// Nil, so that the card does not show the words, while anything is locked. The lock as it was
    /// saved has a say as well, and settings that cannot be read are a lock.
    static func preview(
        of text: String, pass: MacPrivacyPass?, isSavedLocked: Bool = JournalCLI.isPrivacyLocked()
    ) -> String? {
        pass?.isValid == true && !isSavedLocked ? text : nil
    }

    var isShowing: Bool { panel?.isVisible == true }

    /// `text` is on the clipboard already. `preview` is nil while anything is locked: the card then
    /// says that the words are there, and not what they are.
    func show(preview: String?) {
        changeCount = pasteboard.changeCount
        remaining = Self.patience
        isHovered = false
        let panel = panel ?? makePanel()
        self.panel = panel
        let host = ClickThroughHostingView(rootView: ReadyToPasteView(
            preview: preview,
            onHover: { [weak self] in self?.isHovered = $0 },
            onClose: { [weak self] in self?.hide() }))
        host.sizingOptions = []
        panel.contentView = host
        place(panel)
        panel.orderFrontRegardless()
        watch?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick(0.5) }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "Copied. Press Command V where you want it.",
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    func hide() {
        watch?.invalidate()
        watch = nil
        panel?.orderOut(nil)
        // The words do not stay behind in a window nobody sees.
        panel?.contentView = nil
    }

    func tick(_ elapsed: TimeInterval) {
        guard pasteboard.changeCount == changeCount else { return hide() }
        guard !isHovered else { return }
        remaining -= elapsed
        if remaining <= 0 { hide() }
    }

    private func place(_ panel: NSPanel) {
        let visible = FloatingOverlaySpaces.activeScreen()?.visibleFrame ?? .zero
        panel.setFrameOrigin(Self.origin(in: visible))
    }

    /// Bottom right: notifications and the meeting chip have the top.
    static func origin(in visible: NSRect) -> NSPoint {
        NSPoint(x: visible.maxX - ReadyToPasteView.size.width - 14, y: visible.minY + 14)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: ReadyToPasteView.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Sets the level too, so it comes before `adopt`.
        panel.isFloatingPanel = true
        FloatingOverlaySpaces.shared.adopt(panel, as: .chip, reposition: { [weak self, weak panel] in
            if let panel { self?.place(panel) }
        })
        return panel
    }
}

/// The close button works on the first click, although another app has the focus.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct ReadyToPasteView: View {
    static let size = CGSize(width: 320, height: 82)

    let preview: String?
    var onHover: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.accent.opacity(0.14)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Ready to paste").font(.system(size: 12.5, weight: .semibold))
                Text(preview ?? "Your words are on the clipboard.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Text("⌘V")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .frame(height: 17)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Surface.wash(scheme)))
                    Text("in the app you want it in")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(12)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(shape.fill(Palette.paper(scheme)))
        .overlay(shape.strokeBorder(Surface.hairline(scheme), lineWidth: 0.5))
        .onHover(perform: onHover)
    }
}

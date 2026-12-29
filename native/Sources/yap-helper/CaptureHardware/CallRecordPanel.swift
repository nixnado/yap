import AppKit
import SwiftUI

/// What a call app is called, and what it looks like.
struct CallAppFace {
    var name: String
    var icon: NSImage?

    /// The one of the app's bundles that is running, since Teams and Chrome have several.
    static func of(_ app: String) -> CallAppFace {
        let ids = AudioCaptureProfileResolver.callApps.first { $0.bundleIDs[0] == app }?.bundleIDs ?? [app]
        if let running = ids.lazy.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }).first,
           let name = running.localizedName {
            return CallAppFace(name: tidy(name), icon: running.icon)
        }
        guard let url = ids.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first else {
            return CallAppFace(name: "Another app")
        }
        return CallAppFace(
            name: tidy(url.deletingPathExtension().lastPathComponent), icon: NSWorkspace.shared.icon(forFile: url.path))
    }

    /// Zoom's app is called after its website.
    static func tidy(_ name: String) -> String { name == "zoom.us" ? "Zoom" : name }
}

/// What the panel asks.
enum CallQuestion {
    case record, ending

    var title: String { self == .record ? "Record this call?" : "Call ended?" }
    var hint: String { self == .record ? "Let everyone know first" : "Stopping the recording" }
    var no: String { self == .record ? "Not Now" : "Keep Recording" }
    var yes: String { self == .record ? "Record" : "Stop Now" }
    var help: String { self == .record ? "alo won’t ask again during this call" : "It then runs until you stop it" }

    func announcement(_ app: String) -> String {
        self == .record ? "On a call in \(app). Record this call?" : "The call in \(app) seems to have ended. The recording is about to stop."
    }
}

struct CallRecordPromptView: View {
    static let size = CGSize(width: 320, height: 104)

    let face: CallAppFace
    var question = CallQuestion.record
    var onHover: (Bool) -> Void = { _ in }
    var onNo: () -> Void = {}
    var onYes: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                icon.frame(width: 32, height: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(question.title)
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 0) {
                        // A long name gives way, and the reminder stays whole.
                        Text(face.name).truncationMode(.tail)
                        Text(" · \(question.hint)").fixedSize()
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(question.no, action: onNo)
                    .buttonStyle(MatteButtonStyle())
                    .help(question.help)
                Button(question.yes, action: onYes)
                    .buttonStyle(MatteButtonStyle(prominent: true))
            }
        }
        .padding(14)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(shape.fill(Palette.paper(scheme)))
        .overlay(shape.strokeBorder(Surface.hairline(scheme), lineWidth: 0.5))
        .clipShape(shape)
        .onHover(perform: onHover)
    }

    @ViewBuilder
    private var icon: some View {
        if let image = face.icon {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            Image(systemName: "phone.fill").font(.system(size: 18)).foregroundStyle(Palette.accent)
        }
    }
}

/// The offer, and that the recording is about to stop, at the top right. It takes no focus from the
/// call, and goes away by itself. Once it is gone it holds nothing of what it said.
final class CallRecordPanel {
    static let patience: TimeInterval = 20

    private(set) var panel: NSPanel?
    private var timer: Timer?
    /// What happens when nobody answers. Nil for the question that goes by itself, when it is settled
    /// whether the call is over.
    private var onPatienceEnd: (() -> Void)?
    var isWaiting: Bool { timer != nil }

    func show(_ app: String, _ question: CallQuestion, onNo: @escaping () -> Void, onYes: @escaping () -> Void) {
        onPatienceEnd = question == .record ? onNo : nil
        let face = CallAppFace.of(app)
        let panel = panel ?? makePanel()
        self.panel = panel
        let host = CallRecordHostingView(rootView: CallRecordPromptView(
            face: face, question: question,
            onHover: { [weak self] isOver in if isOver { self?.stopWaiting() } else { self?.wait() } },
            onNo: onNo, onYes: onYes))
        host.sizingOptions = []
        panel.contentView = host
        place(panel)
        panel.orderFrontRegardless()
        wait()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: question.announcement(face.name),
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    /// The name and icon of the app and what the buttons do go with it, not only out of sight.
    func hide() {
        stopWaiting()
        onPatienceEnd = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func stopWaiting() {
        timer?.invalidate()
        timer = nil
    }

    private func wait() {
        stopWaiting()
        guard onPatienceEnd != nil, panel?.isVisible == true else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.patience, repeats: false) { [weak self] _ in self?.onPatienceEnd?() }
    }

    private func place(_ panel: NSPanel) {
        let visible = FloatingOverlaySpaces.activeScreen()?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 14, y: visible.maxY - panel.frame.height - 10))
    }

    func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: CallRecordPromptView.size),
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

/// A click on a button counts although the call has the focus.
private final class CallRecordHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

import AppKit
import SwiftUI

/// The Pebble group in Settings ▸ iPhone & Nearby.
struct WearableSettingsSection: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var model: PhoneSyncModel
    @State private var didCopy = false

    init(store: AppStore) {
        _store = ObservedObject(wrappedValue: store)
        _model = ObservedObject(wrappedValue: store.phoneSync)
    }

    private var snapshot: WearableEngine.Snapshot { model.snapshot.wearables }
    private var isLocked: Bool { snapshot.isLockedByWatch || store.config.ambientEncryptWithSecureEnclave }

    var body: some View {
        Section {
            if snapshot.isLockedByWatch {
                LabeledContent {
                    Button("Unlock") { model.wearables?.unlock() }.buttonStyle(MatteButtonStyle(prominent: true))
                } label: {
                    Label("Locked from your watch", systemImage: "lock.fill")
                    Text("Ambient is paused with it. Resume it once you unlock.")
                }
            }

            ForEach(snapshot.devices) { device in
                LabeledContent {
                    Button("Disconnect") { model.wearables?.unpair(device.id) }.buttonStyle(MatteButtonStyle())
                } label: {
                    Label(device.name, systemImage: device.app == .face ? "circle.dashed" : "watch.analog")
                    Text(device.app == .face ? "alo Ink" : "alo")
                }
            }

            if snapshot.devices.contains(where: { $0.app == .face }) {
                Picker("alo Ink style", selection: Binding(
                    get: { snapshot.style }, set: { model.wearables?.setStyle($0) }
                )) {
                    ForEach(WearableFaceStyle.allCases) { Text($0.label).tag($0) }
                }
            }

            LabeledContent {
                HStack(spacing: 8) {
                    WearableInstallButton(title: "alo", resource: "alo-pebble")
                    WearableInstallButton(title: "alo Ink", resource: "alo-ink-watchface")
                }
            } label: {
                Text("Install on Pebble")
                Text("AirDrop it to your iPhone and open it with Pebble. Yap on iPhone can do this too.")
            }

            if let code = snapshot.code, let expiresAt = snapshot.expiresAt, store.config.phoneSyncEnabled {
                pairing(code: code, expiresAt: expiresAt)
            } else {
                LabeledContent {
                    Button("Pair Watch") {
                        didCopy = false
                        if !store.config.phoneSyncEnabled { store.updateConfig { $0.phoneSyncEnabled = true } }
                        model.onStartWearablePairing?()
                    }
                    .buttonStyle(MatteButtonStyle(prominent: snapshot.devices.isEmpty))
                    .disabled(isLocked)
                } label: {
                    Text("Pair a watch")
                    Text(isLocked ? "Not while Yap is locked." : "With Yap on your iPhone it takes one tap there, in Settings → Pebble.")
                }
            }
        } header: {
            Text("Pebble")
        } footer: {
            Text("Works while iPhone Sync is on. Your watch reaches this Mac directly, sealed end to end.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .onAppear { model.onRefresh?() }
    }

    private func pairing(code: String, expiresAt: Date) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Button(didCopy ? "Copied" : "Copy Setup") {
                    guard let line = snapshot.line else { return }
                    NSPasteboard.general.clearContents()
                    // It is a way in for five minutes: not for a clipboard history.
                    NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
                    NSPasteboard.general.setString(line, forType: .string)
                    didCopy = true
                }
                .buttonStyle(MatteButtonStyle(prominent: true))
                Button("Cancel") { model.wearables?.cancelPairing() }.buttonStyle(MatteButtonStyle())
            }
        } label: {
            Text("\(code.prefix(3)) \(code.suffix(3))")
                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityLabel("Pairing code \(code.map(String.init).joined(separator: " "))")
            Text("On your iPhone, open Pebble → alo → Settings and paste the setup. The code alone is enough to pair again over Tailscale.")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Good for \(max(0, Int(expiresAt.timeIntervalSince(context.date).rounded(.up)))) seconds").monospacedDigit()
            }
        }
    }
}

/// Offers one of the watch apps Yap comes with to AirDrop, Mail and the rest.
private struct WearableInstallButton: View {
    let title: String
    let resource: String
    @State private var anchor = NSView()

    var body: some View {
        if let url = Bundle.main.url(forResource: resource, withExtension: "pbw") {
            Button(title) {
                NSSharingServicePicker(items: [url]).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            }
            .buttonStyle(MatteButtonStyle())
            .background(Anchor(view: anchor))
            .help("Share \(title) for Pebble")
        }
    }

    private struct Anchor: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

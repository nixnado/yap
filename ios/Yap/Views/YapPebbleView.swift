import SwiftUI
import UIKit
import YapCore

/// Settings → Pebble: puts alo on the watch and introduces it to the Mac.
struct YapPebbleView: View {
    @EnvironmentObject private var model: YapAppModel
    @EnvironmentObject private var sync: YapSyncManager

    @State private var sharing: SharedApp?
    @State private var pebbles: YapPebbles?
    @State private var isConnecting = false
    @State private var problem: String?

    private struct SharedApp: Identifiable {
        let id: URL
    }

    private var isLocked: Bool { model.isPrivacyLockOnOrUnknown }

    var body: some View {
        Form {
            Section {
                install("alo", "Record, mark, and see what alo is doing", resource: "alo-pebble")
                install("alo Ink", "A watchface that paints your day", resource: "alo-ink-watchface")
            } header: {
                Text("Install on Pebble")
            } footer: {
                Text("Choose Pebble in the share sheet.")
            }

            Section {
                if !sync.isPaired {
                    NavigationLink("Pair Your Mac First", value: YapSettingsRoute.macSync)
                } else {
                    Button {
                        model.asksToPairPebble = true
                    } label: {
                        HStack {
                            Text(isConnecting ? "Connecting…" : "Connect")
                            Spacer()
                            if isConnecting { ProgressView() }
                        }
                    }
                    .disabled(isConnecting || isLocked)
                    .accessibilityIdentifier("pebble_connect")
                }
            } header: {
                Text("Connect to alo")
            } footer: {
                Text(problem ?? (isLocked ? "Off while Privacy Lock is on." : "Open alo or alo Ink on your watch, then tap Connect."))
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(YapTheme.warning))
            }

            if let pebbles, !isLocked, !pebbles.watches.isEmpty {
                Section("Connected") {
                    ForEach(pebbles.watches) { watch in
                        LabeledContent(watch.name, value: watch.isFace ? "alo Ink" : "alo")
                            .swipeActions {
                                Button("Disconnect", role: .destructive) { change(.init(unpair: watch.id)) }
                            }
                    }
                    if pebbles.watches.contains(where: \.isFace) {
                        Picker("Ink Style", selection: Binding(
                            get: { YapPebbleInkStyle(rawValue: pebbles.style) ?? .enso },
                            set: { change(.init(style: $0.rawValue)) }
                        )) {
                            ForEach(YapPebbleInkStyle.allCases) { Text($0.displayName).tag($0) }
                        }
                    }
                }
            }
        }
        .yapSettingsPage()
        .navigationTitle("Pebble")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: isLocked) { await refresh() }
        .refreshable { await refresh() }
        // Back from the Pebble app, where the watch has just paired.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
        .sheet(item: $sharing) { YapActivitySheet(items: [$0.id]) }
        .alert("Connect Pebble to alo?", isPresented: Binding(
            get: { model.asksToPairPebble && sync.isPaired && !isLocked },
            set: { if !$0 { model.asksToPairPebble = false } }
        )) {
            Button("Cancel", role: .cancel) {}
            Button("Connect") { connect() }
        } message: {
            Text("Your watch can record to \(sync.primaryMac?.macName ?? "your Mac"), and see the last thing said there.")
        }
    }

    private func install(_ name: String, _ detail: String, resource: String) -> some View {
        Button {
            sharing = Bundle.main.url(forResource: resource, withExtension: "pbw").map(SharedApp.init)
        } label: {
            LabeledContent {
                Image(systemName: "square.and.arrow.up").foregroundStyle(.secondary)
            } label: {
                Text(name).foregroundStyle(YapTheme.textPrimary)
                Text(detail)
            }
        }
        .accessibilityIdentifier("pebble_install_\(resource)")
    }

    private func connect() {
        guard !isConnecting, !isLocked else { return }
        isConnecting = true
        problem = nil
        Task {
            defer { isConnecting = false }
            do {
                let setup = try await sync.pebbleSetup()
                // Locked while the Mac was asked: what it said is not handed on.
                guard !isLocked, let url = setup.url else { return }
                if await !UIApplication.shared.open(url) { problem = "Install the Pebble app first." }
            } catch {
                problem = Self.words(for: error)
            }
        }
    }

    private func change(_ change: YapPebbleChange) {
        Task {
            do { pebbles = try await sync.pebbles(change: change) } catch { problem = Self.words(for: error) }
        }
    }

    private func refresh() async {
        guard sync.isPaired, !isLocked else { return pebbles = nil }
        if let found = try? await sync.pebbles() { pebbles = found }
    }

    private static func words(for error: Error) -> String {
        switch error as? YapComputeFailure {
        case .privacyLocked: return "alo is locked. Unlock it on your Mac and here."
        case .unsupported: return "Update alo on your Mac first."
        case .unauthorized: return "Pair your Mac with this iPhone again."
        default: return "Your Mac can’t be reached. Is alo open there?"
        }
    }
}

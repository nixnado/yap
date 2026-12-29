import SwiftUI

/// Settings → Models: pick the on-device image model, with license, memory footprint, download status, and
/// Download / Cancel / Delete per model. The switches for where album art appears sit below.
struct LocalImageModelSection: View {
    @ObservedObject var store: AppStore
    @StateObject private var models = LocalImageModelState()

    private var selected: LocalImageModelChoice { store.config.localImageModel }

    var body: some View {
        Section {
            ForEach(LocalImageModelChoice.allCases) { choice in
                LocalImageChoiceRow(
                    choice: choice,
                    selected: selected == choice,
                    files: models.files[choice] ?? .missing,
                    progress: models.progress[choice],
                    error: models.errors[choice],
                    onSelect: { select(choice) },
                    onDownload: { models.download(choice) },
                    onCancel: { models.cancel(choice) },
                    onDelete: { models.delete(choice) }
                )
            }

            Toggle(isOn: Binding(
                get: { store.config.ambientAlbumArtEnabled },
                set: { val in store.updateConfig { $0.ambientAlbumArtEnabled = val } }
            )) {
                Text("Ambient Day album covers")
                Text("Square architectural cover art & adaptive day backdrop in Ambient Timeline")
            }

            Toggle(isOn: Binding(
                get: { store.config.meetingAlbumArtEnabled },
                set: { val in store.updateConfig { $0.meetingAlbumArtEnabled = val } }
            )) {
                Text("Meeting cover art & living header")
                Text("Square object-study covers & Apple Music–style tinted meeting headers")
            }

            Toggle(isOn: Binding(
                get: { store.config.vibeAlbumArtEnabled },
                set: { val in store.updateConfig { $0.vibeAlbumArtEnabled = val } }
            )) {
                Text("Voice Vibes persona art")
                Text("Refracted crystal cover art & adaptive Voice DNA tinting")
            }
        } header: {
            Text("Local Album Art & Visuals")
        } footer: {
            Text("Draws album art for Ambient days, meetings, and Voice Vibes, and \(store.speakImageHotkeyDisplay ?? "⌥⇧I") Speak-an-Image pictures, all on this Mac and never of people. New pictures use the selected model once it is downloaded. It leaves memory shortly after the last picture.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { models.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: LocalImageGenerator.modelStatusDidChangeNotification)) { _ in
            models.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelStorageManager.storageDidChangeNotification)) { _ in
            models.refresh()
        }
    }

    private func select(_ choice: LocalImageModelChoice) {
        store.updateConfig { $0.localImageModel = choice }
        // A model with a size warning, or too big for this Mac, downloads only from its own button.
        let isModest = !choice.showsSizeWarning && choice.fits(physicalMemory: ProcessInfo.processInfo.physicalMemory)
        if isModest, models.files[choice] == .missing {
            models.download(choice)
        }
    }
}

@MainActor
final class LocalImageModelState: ObservableObject {
    enum Files: Equatable, Sendable {
        case missing
        /// In alo's own folder, which alo may delete.
        case downloaded(bytes: Int64)
        /// In the Hugging Face cache, which belongs to other tools too.
        case huggingFace(bytes: Int64)
    }

    @Published var files: [LocalImageModelChoice: Files] = [:]
    @Published var progress: [LocalImageModelChoice: Double] = [:]
    @Published var errors: [LocalImageModelChoice: String] = [:]
    /// Downloads this page started and that still run, so late progress never brings back a finished one.
    private var running: Set<LocalImageModelChoice> = []

    func refresh() {
        Task { [weak self] in
            let files = await PageLoading.run {
                Dictionary(uniqueKeysWithValues: LocalImageModelChoice.allCases.map { ($0, Self.files(of: $0)) })
            }
            // Also shows downloads that Speak-an-Image or the storage tiers started.
            let progress = await LocalImageGenerator.shared.downloadProgress()
            guard let self else { return }
            self.files = files
            // One that was only just started may not be known to the generator yet.
            self.progress = self.progress.filter { self.running.contains($0.key) }
                .merging(progress) { shown, current in max(shown, current) }
        }
    }

    private nonisolated static func files(of model: LocalImageModelChoice) -> Files {
        guard let bytes = LocalImageGenerator.cachedSizeBytes(model) else { return .missing }
        return LocalImageGenerator.isCachedInYapDirectory(model) ? .downloaded(bytes: bytes) : .huggingFace(bytes: bytes)
    }

    func download(_ model: LocalImageModelChoice) {
        guard progress[model] == nil else { return }
        running.insert(model)
        errors[model] = nil
        progress[model] = 0.01
        Task { [weak self] in
            do {
                try await LocalImageGenerator.shared.downloadModel(model) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.running.contains(model) else { return }
                        self.progress[model] = max(self.progress[model] ?? 0, fraction)
                    }
                }
            } catch is CancellationError {
            } catch LocalImageGenerationError.cancelled {
            } catch {
                self?.errors[model] = error.localizedDescription
            }
            self?.running.remove(model)
            self?.progress[model] = nil
            self?.refresh()
        }
    }

    func cancel(_ model: LocalImageModelChoice) {
        running.remove(model)
        errors[model] = nil
        progress[model] = nil
        Task { await LocalImageGenerator.shared.cancelDownload(model) }
    }

    func delete(_ model: LocalImageModelChoice) {
        errors[model] = nil
        Task { [weak self] in
            do {
                try await LocalImageGenerator.shared.deleteModel(model)
            } catch {
                self?.errors[model] = "Couldn't delete: \(error.localizedDescription)"
            }
            self?.refresh()
            NotificationCenter.default.post(name: ModelStorageManager.storageDidChangeNotification, object: nil)
        }
    }
}

struct LocalImageChoiceRow: View {
    let choice: LocalImageModelChoice
    let selected: Bool
    let files: LocalImageModelState.Files
    let progress: Double?
    let error: String?
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    var physicalMemory = ProcessInfo.processInfo.physicalMemory
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var fitsThisMac: Bool { choice.fits(physicalMemory: physicalMemory) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 14))
                .foregroundStyle(
                    selected ? AnyShapeStyle(Palette.accent) : (hovering ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                )
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                // The badges move below the name where the window is narrow.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { title; badges }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        HStack(spacing: 6) { badges }
                    }
                }
                Text(choice.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = choice.licenseNote {
                    HStack(spacing: 4) {
                        Text(note.text)
                            .foregroundStyle(.secondary)
                        Link("See the terms", destination: note.url)
                    }
                    .font(.caption)
                }
                HStack(spacing: 8) {
                    chip(symbol: "memorychip", text: "~\(LocalLLMChoiceRow.ramText(choice.approxPeakRAMGB)) RAM")
                    statusChip
                }
                .padding(.top, 1)
                if choice.showsSizeWarning || !fitsThisMac {
                    Text(choice.sizeWarningText)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            trailingControl
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if !selected { onSelect() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choice.displayName)
        .accessibilityAddTraits(selected ? .isSelected : .isButton)
        .accessibilityAction { if !selected { onSelect() } }
    }

    private var title: some View {
        Text(choice.displayName)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private var badges: some View {
        badge(choice.licenseBadge, tint: selected ? Palette.accent : nil)
        if !fitsThisMac {
            badge("Best with \(choice.minRecommendedRAMGB) GB+", tint: .orange)
        } else if choice.showsSizeWarning {
            badge("Large download", tint: .orange)
        }
    }

    @ViewBuilder
    private var trailingControl: some View {
        if let progress {
            HStack(spacing: 6) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
                    .frame(width: 64)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 32, alignment: .trailing)
                Button("Cancel", action: onCancel)
                    .buttonStyle(MatteButtonStyle())
            }
            .padding(.top, 2)
        } else {
            switch files {
            case .downloaded:
                Button("Delete", action: onDelete)
                    .buttonStyle(MatteButtonStyle())
                    .help("Remove the downloaded weights. You can download them again anytime.")
            case .huggingFace:
                Text("Installed")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .help("These weights are in the Hugging Face cache on this Mac, so alo doesn't delete them.")
            case .missing:
                Button("Download", action: onDownload)
                    .buttonStyle(MatteButtonStyle())
            }
        }
    }

    private var statusChip: some View {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        if progress != nil {
            return chip(symbol: "arrow.down.circle", text: "Downloading \(choice.downloadSizeLabel)")
        }
        switch files {
        case .downloaded(let bytes): return chip(symbol: "checkmark.circle", text: "Downloaded · \(size(bytes))")
        case .huggingFace(let bytes): return chip(symbol: "checkmark.circle", text: "Hugging Face cache · \(size(bytes))")
        case .missing: return chip(symbol: "arrow.down.circle", text: "\(choice.downloadSizeLabel) download")
        }
    }

    private func badge(_ text: String, tint: Color?) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(tint ?? Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                Capsule().fill(tint.map { $0.opacity(scheme == .dark ? 0.2 : 0.14) } ?? Surface.control(scheme))
            )
    }

    private func chip(symbol: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

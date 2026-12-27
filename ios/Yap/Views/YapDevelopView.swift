import SwiftUI
import UIKit
import YapCore

/// "The Negative Stays", after the shot: the film, the shape and the border of a photo, chosen again or taken back.
/// The picture is drawn from the negative each time, and the photo is another one once Done is tapped. The films that
/// suit the light it was taken in come first; all of them are there.
struct YapDevelopView: View {
    let moment: YapVisualMoment
    let done: (Bool) -> Void

    @ObservedObject private var visual = YapVisualCaptureService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var recipe: YapDevelopRecipe
    @State private var negative: Data?
    @State private var small: Data?
    @State private var preview: UIImage?
    @State private var isSaving = false
    @State private var hasFailed = false
    private let before: YapDevelopRecipe
    private let stocks: [YapBuiltInFilmStock]

    init(moment: YapVisualMoment, done: @escaping (Bool) -> Void) {
        self.moment = moment
        self.done = done
        let kept = moment.negative?.recipe ?? YapDevelopRecipe(viewport: YapFramelineViewport(width: 0, height: 0, isLandscape: false))
        before = kept
        stocks = YapFilmOrderPolicy.sorted(YapBuiltInFilmStock.all, kelvin: moment.negative?.kelvin, iso: moment.negative?.iso)
        _recipe = State(initialValue: kept)
    }

    /// Whether there is anything to develop it from.
    static func isOffered(for moment: YapVisualMoment) -> Bool {
        moment.negative != nil && moment.page == nil && !moment.isLocked && !moment.isRedacted && !moment.isVideo
    }

    private var isLocked: Bool { visual.isPrivacyLocked }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ZStack {
                    if let preview, !isLocked {
                        Image(uiImage: preview).resizable().scaledToFit().transition(.opacity)
                    } else if hasFailed {
                        Text("The negative can’t be read.").foregroundStyle(.white.opacity(0.7))
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                VStack(spacing: 4) {
                    films
                    strip {
                        chip(YapNaturalOpticsPlan.label, isOn: recipe.isNatural) { recipe.isNatural.toggle() }
                        ForEach(YapCameraAspectRatio.allCases, id: \.self) { ratio in
                            chip(YapFramelineMatte.name(ratio), isOn: recipe.ratio == ratio) { recipe.ratio = ratio }.accessibilityLabel(ratio.spoken)
                        }
                    }
                    strip {
                        ForEach(YapFilmRebateStyle.allCases) { style in
                            chip(style.label, isOn: recipe.rebate == style) { recipe.rebate = style }
                        }
                        if recipe.isAnything {
                            chip("Original", isOn: false) { recipe = recipe.cleared }
                                .accessibilityHint("Takes all of it back")
                                .accessibilityIdentifier("develop_original")
                        }
                    }
                }
                .disabled(isSaving || negative == nil)
            }
            .padding(.vertical, 12)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Develop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView() } else {
                        Button("Done", action: save).disabled(recipe == before || negative == nil).accessibilityIdentifier("develop_done")
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .task {
            negative = visual.negative(of: moment)
            hasFailed = negative == nil
            guard let negative else { return }
            small = await Task.detached(priority: .userInitiated) {
                YapVisualImageProcessor.decode(negative, maxPixel: 1_200).flatMap { YapVisualImageProcessor.jpegData($0, quality: 0.9) }
            }.value
        }
        .task(id: Wanted(recipe: recipe, isReady: small != nil)) {
            guard let small else { return }
            let order = YapFilmOrder(recipe, takenAt: moment.capturedAt)
            let drawn = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                var data: Data? = small
                if order.isAnything { data = autoreleasepool { YapFilmDeveloper.develop(small, order) } }
                return data.flatMap { YapVisualImageProcessor.decode($0, maxPixel: 1_200) }.map { UIImage(cgImage: $0) }
            }.value
            guard !Task.isCancelled, !visual.isLockedNow() else { return }
            withAnimation(.easeOut(duration: 0.12)) { preview = drawn }
        }
        .onChange(of: isLocked) { _, isLocked in
            guard isLocked else { return }
            (negative, small, preview) = (nil, nil, nil)
            dismiss()
        }
        .interactiveDismissDisabled(isSaving)
        .accessibilityIdentifier("develop_view")
    }

    private struct Wanted: Equatable {
        var recipe: YapDevelopRecipe
        var isReady: Bool
    }

    private func save() {
        guard !visual.isLockedNow() else { return }
        isSaving = true
        Task {
            let isDone = await visual.develop(moment.id, as: recipe)
            isSaving = false
            if isDone { YapHaptics.success() } else { YapHaptics.warning() }
            done(isDone)
            if isDone { dismiss() }
        }
    }

    // MARK: Pieces

    private var films: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                film(nil)
                // One of the user's own stays to choose while the photo has it.
                if let own = before.film, YapBuiltInFilmStock.stock(id: own.id) == nil {
                    chip(own.name, isOn: recipe.film?.id == own.id) { (recipe.film, recipe.stockCode) = (own, before.stockCode) }
                }
                ForEach(stocks) { film($0) }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 56)
    }

    private func film(_ stock: YapBuiltInFilmStock?) -> some View {
        let isOn = recipe.film?.id == stock?.id
        let low = stock?.swatchLow ?? .init(0.24, 0.24, 0.26), high = stock?.swatchHigh ?? .init(0.55, 0.55, 0.58)
        return Button {
            YapHaptics.light()
            recipe.film = stock?.makeRecipe()
            recipe.stockCode = stock?.code
        } label: {
            VStack(spacing: 4) {
                Text(stock?.code ?? "STD").font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(
                        LinearGradient(colors: [Color(red: low.r, green: low.g, blue: low.b), Color(red: high.r, green: high.g, blue: high.b)], startPoint: .bottomLeading, endPoint: .topTrailing),
                        in: Capsule())
                Text(stock?.name ?? "Clean").font(.caption2.weight(isOn ? .bold : .medium)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minWidth: 60, minHeight: 50)
            .background(Color.white.opacity(isOn ? 0.24 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stock?.name ?? "No film")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("develop_film_\(stock?.code ?? "clean")")
    }

    private func strip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4, content: content).padding(.horizontal, 12) }.frame(height: 44)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            YapHaptics.light()
            action()
        } label: {
            Text(title).font(.footnote.weight(.semibold).monospacedDigit()).lineLimit(1).fixedSize()
                .foregroundStyle(isOn ? Color.black : .white.opacity(0.9))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(isOn ? Color.white : Color.white.opacity(0.1), in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

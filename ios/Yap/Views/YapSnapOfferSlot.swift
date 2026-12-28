import SwiftUI
import YapCore

/// The line of the Saved pill that says where a photo went, which one question about the photo may
/// take the place of: the sentence that was said as it was taken, or what was said to it. A tap makes it the
/// photo's caption. Under Privacy Lock, near somebody in Ghost Mode and for a locked photo it is the line.
struct YapSnapOfferSlot<Destination: View>: View {
    let moment: YapVisualMoment
    @ViewBuilder var destination: Destination
    @EnvironmentObject private var offers: YapCameraOffers

    var body: some View {
        ZStack(alignment: .leading) {
            if offers.momentID == moment.id, !moment.isLocked, let words = offers.words {
                Button(action: offers.takeWords) {
                    HStack(spacing: 6) {
                        Image(systemName: offers.isCaptioned ? "checkmark" : "text.quote").imageScale(.small).foregroundStyle(.white.opacity(0.7))
                        Text(offers.isCaptioned ? words.text : "“\(words.text)”").lineLimit(2)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(offers.isCaptioned)
                .yapReelPrivate("words")
                .transition(.opacity)
                .accessibilityHint(offers.isCaptioned ? "" : "Makes it the caption")
                .accessibilityIdentifier("camera_offer_words")
            } else {
                destination.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: offers.words)
        .animation(.easeOut(duration: 0.2), value: offers.isCaptioned)
    }
}

/// What else can be done about the photo that was just taken, under its pill. Nothing most of the time.
struct YapSnapOfferChips: View {
    let moment: YapVisualMoment
    let takeAfter: () -> Void
    let page: (YapCameraUnderstandingPolicy.PageOffer) -> Void
    let swap: () -> Void
    var keepTake: ((UUID) -> Void)? = nil
    var keepAllTakes: (() -> Void)? = nil
    @EnvironmentObject private var offers: YapCameraOffers

    var body: some View {
        let isAny = offers.momentID == moment.id && !moment.isLocked
        VStack(spacing: 6) {
            if isAny, offers.momentTakes.count > 1, let keepTake {
                momentStackStrip(takes: offers.momentTakes, keepTake: keepTake)
            }
            HStack(spacing: 8) {
                if isAny, let after = offers.after, offers.momentTakes.count <= 1 {
                    chip("The One After", id: "camera_offer_after", action: takeAfter) {
                        Image(uiImage: after).resizable().scaledToFill().frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .accessibilityHint("Takes the photo's place")
                }
                if isAny, let offer = offers.page {
                    chip(offer.rawValue, id: "camera_offer_page") { page(offer) } picture: { Image(systemName: offer == .addPage ? "doc.badge.plus" : "perspective") }
                }
                if isAny, let name = offers.swapWith {
                    chip("Swap with \(name)", id: "camera_offer_swap", action: swap) { Image(systemName: "arrow.left.arrow.right") }
                        .accessibilityHint("Gives this photo for theirs, once they say so too")
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: offers.after == nil)
        .animation(.easeOut(duration: 0.2), value: offers.momentTakes.count)
        .animation(.easeOut(duration: 0.2), value: offers.page)
        .animation(.easeOut(duration: 0.2), value: offers.swapWith)
    }

    private func momentStackStrip(takes: [YapCameraOffers.MomentTake], keepTake: @escaping (UUID) -> Void) -> some View {
        let unsavedCount = takes.filter { !$0.isSaved && !$0.isPrimary }.count
        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(takes) { take in
                        Button {
                            guard !take.isSaved else { return }
                            keepTake(take.id)
                        } label: {
                            VStack(spacing: 2) {
                                ZStack(alignment: .topTrailing) {
                                    Image(uiImage: take.thumbnail)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(
                                                    take.isPrimary ? Color(red: 0.98, green: 0.78, blue: 0.30) : (take.isSaved ? Color.green.opacity(0.85) : Color.white.opacity(0.28)),
                                                    lineWidth: take.isPrimary ? 1.5 : 1
                                                )
                                        )
                                    if take.isSaved {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(take.isPrimary ? Color(red: 0.98, green: 0.78, blue: 0.30) : .green)
                                            .background(Circle().fill(Color.black.opacity(0.75)))
                                            .offset(x: 3, y: -3)
                                    }
                                }
                                Text(take.offsetLabel)
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(take.isPrimary ? "Original click, saved" : "Version \(take.offsetLabel), \(take.isSaved ? "saved" : "tap to keep both")")
                    }
                }
                .padding(.horizontal, 4)
            }
            if unsavedCount > 0, let keepAllTakes {
                Button(action: keepAllTakes) {
                    Text("Keep +\(unsavedCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Color(red: 0.99, green: 0.97, blue: 0.92), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("camera_offer_keep_all_takes")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
        .yapReelPrivate("moment_stack")
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .accessibilityIdentifier("camera_moment_stack_strip")
    }

    private func chip<Picture: View>(
        _ title: String, id: String, action: @escaping () -> Void, @ViewBuilder picture: () -> Picture
    ) -> some View {
        let picture = picture()
        return Button(action: action) {
            HStack(spacing: 6) {
                picture
                Text(title).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(minHeight: 36)
            .yapCameraGlass(in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
        .accessibilityIdentifier(id)
    }
}

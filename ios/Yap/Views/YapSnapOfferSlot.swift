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
    @EnvironmentObject private var offers: YapCameraOffers

    var body: some View {
        let isAny = offers.momentID == moment.id && !moment.isLocked
        HStack(spacing: 8) {
            if isAny, let after = offers.after {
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
        .animation(.easeOut(duration: 0.2), value: offers.after == nil)
        .animation(.easeOut(duration: 0.2), value: offers.page)
        .animation(.easeOut(duration: 0.2), value: offers.swapWith)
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

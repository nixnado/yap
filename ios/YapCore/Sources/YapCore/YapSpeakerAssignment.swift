import Foundation

/// A meeting's names take precedence over the same names in People & Voices.
public struct YapSpeakerAssignmentOptions: YapPrivateContent, Sendable {
    public let showYou: Bool
    public let inMeeting: [YapSpeakerTalkShare]
    public let people: [YapPersonSummary]
    public let customName: String?
    /// Return uses the existing spelling for an exact match, just like tapping the row.
    public let submittedName: String?

    public init(currentSpeaker: String, shares: [YapSpeakerTalkShare], people: [YapPersonSummary], query: String) {
        let typed = YapSpeakerLabel.cleaned(query)
        let needle = typed ?? ""
        func matches(_ name: String) -> Bool {
            needle.isEmpty || name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }

        let selfName = YapPeopleLibrary.selfName
        let isSelf = YapSpeakerPalette.isYou(currentSpeaker)
        showYou = !isSelf && (matches(selfName) || YapSpeakerPalette.isYou(needle))

        var seen = Set([YapSpeakerPalette.normalized(currentSpeaker)])
        func include(_ name: String) -> Bool {
            !YapEditorialFormat.isGenericSpeaker(name) && !YapSpeakerPalette.isYou(name)
                && seen.insert(YapSpeakerPalette.normalized(name)).inserted && matches(name)
        }
        inMeeting = shares.filter { include($0.speaker) }
        self.people = people.filter { !$0.isYou && include($0.name) }

        let key = YapSpeakerPalette.normalized(needle)
        let existing = inMeeting.first { $0.id == key }?.speaker
            ?? self.people.first { YapSpeakerPalette.normalized($0.name) == key }?.name
        if YapSpeakerPalette.isYou(needle) {
            submittedName = isSelf ? nil : selfName
            customName = nil
        } else {
            // Allow correcting capitalization, but never offer the exact same label.
            customName = existing == nil && typed != currentSpeaker ? typed : nil
            submittedName = existing ?? customName
        }
    }
}

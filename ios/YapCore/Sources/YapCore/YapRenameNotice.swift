import Foundation

/// "Yap is now alo", once, for people who had it under the former name.
public enum YapRenameNotice {
    public static let title = "Yap is now alo"
    public static let detail = "The same app, with the same journal and settings, all still on this iPhone. Only the name is new."

    /// - `pending`: for somebody who had Yap; not on screen yet.
    /// - `done`: shown, or never meant for them.
    public enum State: String, Codable, Sendable { case pending, done }
}

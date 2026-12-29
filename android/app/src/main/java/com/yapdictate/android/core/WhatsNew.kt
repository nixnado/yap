package com.yapdictate.android.core

/** One thing that's new, and where to try it: a trick for the Playground, a page of Settings, or a link. */
class News(val title: String, val about: String, val trick: Trick? = null, val page: String? = null, val link: String? = null)

/** What's new in Yap for Android, the newest first. */
object WhatsNew {
    class Edition(val name: String, val news: List<News>)

    val editions = listOf(
        Edition(
            "This week", listOf(
                News("Write from alo to alo", "To people whose card you have, on Android, iPhone and Mac. No account and no server: it goes straight to them on the same Wi-Fi, and waits until then.", link = "card"),
                News("Your alo ID", "A card people scan to add you, with no account and no number. Theirs goes on their page in People, and your Mac can have the same one.", link = "card"),
                News("Lift, listen, answer", "In somebody's conversation, lift the phone to your ear: it reads you what they wrote, hears your answer, and sends it three seconds after you lower it.", link = "people"),
                News("A camera", "Swipe the microphone to the right, on the keyboard or here, and it's a camera. It reads words and codes, and what you take goes to the chat you're in.", link = "camera"),
                News("A buzz of their own", "Tap a rhythm on somebody's page, under Keyboard, and that's how your phone feels when they write.", link = "people"),
                News("Yap is now alo", "The same app with a new name and icon. Everything you had is still here."),
                News("alo Originals", "A new look for all of alo: one ribbon, quiet paper, and curves that flow. What you had is still there, as Yap Tribute.", page = "Themes"),
                News("Hear who it was", "Link somebody to the voice your Mac or this phone knows. What they say in Ambient is on their page, next to what they write.", link = "people"),
                News("What your Mac heard", "Ambient keeps up with your Mac by itself, and shows once what both of them heard.", page = "MacSync"),
                News("Whose chat is it?", "Open a chat with somebody new and the People button asks who they are. One tap links it, and one takes it back.", link = "people"),
                News("What they asked you", "A person's page shows what they asked this week, what you promised, and what's still to answer.", link = "people"),
                News("Search everything", "One search over what Ambient heard, what you dictated, your notes and your messages.", link = "search"),
                News("Ghost Mode", "Tell every alo around you not to listen, without saying who you are. Yours keeps quiet for other ghosts.", page = "Privacy"),
                News("A lock that stays shut", "Privacy Lock now hides your notes, history and clipboard too, and holds even if alo's settings get damaged.", page = "Privacy"),
                News("Hear your name", "alo tells you when your name, or a word you're waiting for, is said.", page = "Ambient"),
                News("Knock to mark", "Two knocks on the back of the phone mark the moment.", page = "Ambient"),
                News("Always in sight", "While alo listens, the status bar says for how long. Pause, mark and stop are in the notification."),
                News("Share to alo", "Share words, links and pictures from any app. They become a note, or a sticker."),
                News("Three new widgets", "Launchpad, Catch-Up and Rhythm.", page = "Widgets"),
                News("Sounds", "Twelve ways for alo to say it's listening.", page = "Sounds"),
                News("Sums as you type", "Type 12*9= and alo has the answer.", page = "Keyboard"),
                News("Other letter layouts", "AZERTY, QWERTZ, Dvorak, Colemak and Workman, for typing and for swiping.", page = "Keyboard"),
            )
        ),
        Edition(
            "Before that", listOf(
                News("The Playground", "Everything the keyboard can do, to play with.", trick = Trick.REPLY_PAD),
                News("Lens", "Hold space and slide: the words come up large, and yours to swap.", trick = Trick.LENS),
                News("Shorthand", "Type “hw r u” and get the whole sentence.", trick = Trick.SHORTHAND),
                News("People", "One conversation with each person, whichever apps you talk in."),
            )
        ),
    )
}

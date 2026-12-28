package com.yapdictate.android.ime

/**
 * Nine replies to a message, from No to Yes across and from Brief to Warm upward, there as fast as
 * a finger moves. None says anything you didn't choose with it: no reason, no time and no promise.
 */
internal object StanceReplies {

    /** [across]: 0 No, 1 Maybe, 2 Yes. [up]: 0 Brief, 1 Plain, 2 Warm. */
    fun reply(to: String, across: Int, up: Int): String =
        replies.getValue(kind(to))[across.coerceIn(0, 2)][up.coerceIn(0, 2)]

    /** "Yes, Warm" */
    fun name(across: Int, up: Int): String = "${ANSWERS[across.coerceIn(0, 2)]}, ${TONES[up.coerceIn(0, 2)]}"

    private val ANSWERS = listOf("No", "Maybe", "Yes")
    private val TONES = listOf("Brief", "Plain", "Warm")

    /** What a message wants of you, as far as its words say. English only: anything else is [Other], whose replies fit most things. */
    internal enum class Wants {
        /** Something to do together, or a time for it. */
        Plan,
        /** Something you're to do. */
        Request,
        /** Something you're to say, and yes or no will do. */
        Question,
        /** "When are you coming?" A yes means that you'll say, and not what. */
        Open,
        /** "How are you?" */
        Greeting,
        Thanks, Apology, Other,
    }

    private val asked = Regex("""\b(?:can|could|would|will) you\b|\bplease\b|\bdo you mind\b|\bneed you to\b""")
    private val together = Regex("""\b(?:lunch|dinner|coffee|drinks|breakfast|meet|meeting|call|come over|join|free|available|catch up|get together|see you|let's|work for you|how about|shall we|should we|why don't we|do you want to)\b|(?:^|[.!?,\n]\s*)(?:you )?(?:want to|wanna)\b""")
    private val invited = Regex("""\blet's\b|\bjoin (?:us|me)\b""")
    private val greeted = Regex("""\b(?:how(?: are|'re|'s| is| have) (?:you|things|it going|everything|life)\b(?! (?:going|coming|getting|doing (?:this|that|it)|planning))|what's up\b(?! with\b))""")
    /** It asks for more than a yes. "How about" and "why don't we" don't. */
    private val open = Regex("""^\s*(?:[^,]*,\s*)?(?:(?:hey|hi|hello)\s+(?:\S+\s+)?|(?:and|so|ok|okay|but|also)\s+)?(?:when|where|who|whose|which|why|what|how)(?:'s|'re)?\b(?! about\b| if\b| don't (?:we|you)\b| not\b)""")
    /** After a plan it asks for a yes to that. */
    private val opinion = Regex("""\bwhat do you (?:think|say)\b""")
    private val thanked = Regex("""\b(?:thanks|thank you|thx|appreciate)\b""")
    private val sorry = Regex("""\b(?:sorry|apologi[sz]e|my bad|apologies)\b""")

    internal fun kind(message: String): Wants {
        val text = message.take(LONGEST).replace('’', '\'').lowercase()
        val asks = '?' in text
        return when {
            asked.containsMatchIn(text) -> if (asks && together.containsMatchIn(text)) Wants.Plan else Wants.Request
            // Before a plan: "What time is dinner?" has no yes for an answer.
            asks && !(opinion.containsMatchIn(text) && together.containsMatchIn(text)) && isOpen(text.substringBeforeLast('?').split('.', '!', '?', '\n').last()) -> Wants.Open
            together.containsMatchIn(text) && (asks || invited.containsMatchIn(text)) -> Wants.Plan
            greeted.containsMatchIn(text) -> Wants.Greeting
            asks -> Wants.Question
            thanked.containsMatchIn(text) -> Wants.Thanks
            sorry.containsMatchIn(text) -> Wants.Apology
            else -> Wants.Other
        }
    }

    private fun isOpen(question: String) = open.containsMatchIn(question) && !greeted.containsMatchIn(question)

    private const val LONGEST = 2_000

    /** No, Maybe and Yes, each Brief, Plain and Warm. */
    private val replies: Map<Wants, List<List<String>>> = mapOf(
        Wants.Plan to listOf(
            listOf("Can't, sorry.", "I can't make that one, sorry.", "I'd love to, but I can't make it this time. Hope we can do it soon!"),
            listOf("Not sure yet.", "I'm not sure yet if that works for me.", "Sounds lovely! I'm just not sure yet if I can make it."),
            listOf("Works for me.", "Yes, that works for me.", "Yes, that sounds great! Looking forward to it."),
        ),
        Wants.Request to listOf(
            listOf("Can't, sorry.", "I'm not able to do that, sorry.", "I'm so sorry, I can't help with this one. Thanks for understanding!"),
            listOf("Not sure I can.", "I'm not sure yet if I can do that.", "Thanks for asking! I'm not sure yet if I can help with this one."),
            listOf("Will do.", "Yes, I can do that.", "Of course, happy to help!"),
        ),
        Wants.Question to listOf(
            listOf("No.", "No, I don't think so.", "I don't think so, sorry! Thanks for checking with me."),
            listOf("Not sure.", "I'm not sure about that.", "Good question! I'm really not sure."),
            listOf("Yes.", "Yes, that's right.", "Yes, absolutely! Thanks for checking."),
        ),
        Wants.Open to listOf(
            listOf("No idea, sorry.", "I don't know, sorry.", "I'm so sorry, I really don't know!"),
            listOf("Not sure.", "I'm not sure about that.", "Good question! I'm really not sure."),
            listOf("Sure.", "Sure, let me think.", "Of course, happy to say! Let me think."),
        ),
        Wants.Greeting to listOf(
            listOf("Not great.", "Not so great. How about you?", "Not so great, but thank you for asking! How are you?"),
            listOf("So-so.", "All right, thanks. And you?", "Not too bad, thank you for asking! How are you?"),
            listOf("Good, thanks!", "I'm good, thanks. And you?", "I'm really good, thank you for asking! How are you?"),
        ),
        Wants.Thanks to listOf(
            listOf("No need.", "No need to thank me.", "Oh, no need to thank me at all!"),
            listOf("Sure.", "No problem.", "No problem at all, any time!"),
            listOf("You're welcome.", "You're welcome, glad it helped.", "You're so welcome! Happy I could help."),
        ),
        Wants.Apology to listOf(
            listOf("This isn't OK.", "I appreciate that, but it isn't OK with me.", "Thank you for saying so, I do appreciate it. It still isn't OK with me, though."),
            listOf("Noted.", "Thanks for letting me know.", "Thank you for telling me, I appreciate it."),
            listOf("No worries.", "It's fine, no worries.", "No worries at all, please don't give it another thought!"),
        ),
        Wants.Other to listOf(
            listOf("I don't agree.", "I don't agree with that.", "I see where you're coming from, but I see it differently."),
            listOf("Got it.", "Thanks for letting me know.", "Thank you so much for letting me know!"),
            listOf("Agreed.", "Yes, I agree.", "Yes, I completely agree! Thanks for sharing."),
        ),
    )
}

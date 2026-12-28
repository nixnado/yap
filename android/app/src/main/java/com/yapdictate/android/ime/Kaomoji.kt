package com.yapdictate.android.ime

/** A face or a sign made of ordinary characters, typed as it stands. [name] says what it is to those who can't see it. */
internal class Kaomoji(val text: String, val name: String, val group: KaomojiGroup, aliases: List<String>) {
    /** Everything it's found by, a space on either side: its name and other words for it, then its group. */
    internal val phrases = (listOf(name) + aliases + group.title).map { " ${Kaomojis.fold(it)} " }
}

/** What there is, in the order it's shown: the faces, then the signs. */
internal enum class KaomojiGroup(val title: String, val isFace: Boolean = false) {
    HAPPY("Happy", isFace = true),
    LOVE("Love", isFace = true),
    SAD("Sad", isFace = true),
    UPSET("Upset", isFace = true),
    GESTURES("Gestures", isFace = true),
    ANIMALS("Animals", isFace = true),
    ARROWS("Arrows"),
    PUNCTUATION("Punctuation"),
    MATH("Math"),
    KEYS("Mac keys"),
    MARKS("Marks"),
    CURRENCY("Currency"),
}

/** Faces and signs, a short list and not all there are. The iPhone's, word for word. */
internal object Kaomojis {
    /** A line for each: `text | name | other words`, if there are any. */
    private fun table(group: KaomojiGroup, lines: String): List<Kaomoji> = lines.trim().lines().map { line ->
        val parts = line.trim().split(" | ")
        Kaomoji(parts[0], parts[1], group, parts.getOrNull(2)?.split(',').orEmpty())
    }

    val all: List<Kaomoji> by lazy {
        table(KaomojiGroup.HAPPY, """
            (◕‿◕) | Smile | happy,cute
            (^_^) | Happy | smile,joy
            (＾▽＾) | Big smile | happy,laugh
            (≧▽≦) | Delighted | happy,excited,yay
            (¬‿¬) | Smirk | sly,wink
            (•‿•) | Content | smile,calm
            (⌐■_■) | Sunglasses | cool,deal with it
            (☞ﾟヮﾟ)☞ | Finger guns | point,ayy
            ٩(◕‿◕)۶ | Hooray | yay,cheer
            \(^o^)/ | Arms up | yay,cheer,hooray
            (づ｡◕‿‿◕｡)づ | Hug | love,cuddle
            (✿◠‿◠) | Flower smile | cute,happy
        """) +
        table(KaomojiGroup.LOVE, """
            (♥‿♥) | Heart eyes | love,adore
            (´∀｀)♡ | Fond | love,heart
            (っ˘з(˘⌣˘) | Kiss | love
            ♡(˃͈ દ ˂͈ ༶ ) | Smitten | love,heart
            ( ˘ ³˘)♥ | Blowing a kiss | love,heart
        """) +
        table(KaomojiGroup.SAD, """
            (╥_╥) | Crying | sad,tears
            (T_T) | Tears | sad,cry,crying
            (；ω；) | Teary | sad,cry
            (｡•́︿•̀｡) | Pout | sad,upset
            (._.) | Down | sad,meh
            orz | Bowed down | defeat,sorry
        """) +
        table(KaomojiGroup.UPSET, """
            (╯°□°)╯︵ ┻━┻ | Table flip | angry,rage,flip
            ┬─┬ノ( º _ ºノ) | Table back | calm,unflip,sorry
            ಠ_ಠ | Disapproval | stare,really,look
            (ಠ益ಠ) | Rage | angry,mad
            (｀Д´) | Angry | mad,shout
            (-_-) | Unimpressed | meh,annoyed
            (⊙_⊙) | Shocked | surprised,wow
            (°ロ°) | Startled | surprised,omg
            (・_・;) | Nervous | sweat,awkward
        """) +
        table(KaomojiGroup.GESTURES, """
            ¯\_(ツ)_/¯ | Shrug | idk,dunno,whatever
            (￣^￣)ゞ | Salute | yes sir,roger
            m(_ _)m | Bow | sorry,thanks,please
            (｡◕‿◕)ノ | Wave | hi,hello,bye
            (ง'̀-'́)ง | Fighting | fight,you can do it
            ᕕ( ᐛ )ᕗ | Strut | walk,run,go
            ヽ(•‿•)ノ | Dance | party,yay
            (－_－) zzZ | Asleep | sleep,tired,zzz
            (・・?) | Puzzled | confused,what,huh
            _(:3」∠)_ | Lying down | tired,lazy
            ( •_•)>⌐■-■ | Putting on sunglasses | cool
        """) +
        table(KaomojiGroup.ANIMALS, """
            ʕ•ᴥ•ʔ | Bear | cute
            (=^･ω･^=) | Cat | kitty,meow
            (U・x・U) | Dog | puppy
            (・⊝・) | Penguin | bird
            (\_/) | Bunny | rabbit
            <>< | Fish | sea
        """) +
        table(KaomojiGroup.ARROWS, """
            → | Right arrow | next,to
            ← | Left arrow | back,from
            ↑ | Up arrow
            ↓ | Down arrow
            ↔ | Left and right arrow | both,swap
            ↕ | Up and down arrow | both
            ↗ | Up-right arrow | external,link
            ↘ | Down-right arrow
            ⇒ | Double right arrow | implies,therefore
            ⇐ | Double left arrow
            ⇔ | Double left and right arrow | iff,equivalent
            ↩ | Return arrow | reply,undo
            ↻ | Clockwise arrow | refresh,reload,redo
        """) +
        table(KaomojiGroup.PUNCTUATION, """
            — | Em dash | long dash
            – | En dash | range
            · | Middle dot | interpunct,separator
            • | Bullet | list,dot
            … | Ellipsis | dots
            « | Left guillemet | quote
            » | Right guillemet | quote
            ¿ | Inverted question mark | spanish
            ¡ | Inverted exclamation mark | spanish
            § | Section | legal
            ¶ | Paragraph | pilcrow
            † | Dagger | footnote
        """) +
        table(KaomojiGroup.MATH, """
            ± | Plus or minus | plus minus
            × | Times | multiply,by
            ÷ | Divided by | divide,division
            ≈ | Approximately | about,roughly
            ≠ | Not equal | different
            ≤ | Less than or equal | at most
            ≥ | Greater than or equal | at least
            ° | Degree | temperature,angle
            ∞ | Infinity | forever
            √ | Square root | root
            π | Pi
            ∑ | Sum | sigma
            ∆ | Delta | change,difference
            µ | Micro | mu
            ½ | One half | fraction
            ¼ | One quarter | fraction
            ¾ | Three quarters | fraction
            ² | Squared | power,superscript
            ³ | Cubed | power,superscript
            ‰ | Per mille | thousand
        """) +
        table(KaomojiGroup.KEYS, """
            ⌘ | Command | cmd
            ⌥ | Option | alt
            ⌃ | Control | ctrl
            ⇧ | Shift
            ⇪ | Caps Lock
            ⎋ | Escape | esc
            ⇥ | Tab
            ⏎ | Return key | enter
            ⌫ | Delete | backspace
            ⌦ | Forward delete
            ␣ | Space key
            ⏏ | Eject
        """) +
        table(KaomojiGroup.MARKS, """
            ✓ | Check mark | tick,done,yes
            ✗ | Cross mark | x,no,wrong
            ☐ | Empty checkbox | todo
            ☑ | Checked box | done,todo
            ★ | Star | favorite
            ☆ | Empty star | favorite
            ♥ | Heart | love
            ♪ | Music note | song
            © | Copyright
            ® | Registered
            ™ | Trademark | tm
            № | Number | numero
            ※ | Reference mark | note
        """) +
        table(KaomojiGroup.CURRENCY, """
            € | Euro | eur
            £ | Pound | gbp,sterling
            ¥ | Yen | jpy,yuan
            ₹ | Rupee | inr
            ₩ | Won | krw
            ₿ | Bitcoin | btc
            ¢ | Cent
        """)
    }

    fun of(group: KaomojiGroup): List<Kaomoji> = all.filter { it.group == group }

    /** What [query] finds, best first, ranked as [EmojiCatalog.search] does. A face or sign finds itself. */
    fun search(query: String, limit: Int = 60): List<Kaomoji> {
        all.firstOrNull { it.text == query.trim() }?.let { return listOf(it) }
        val whole = fold(query)
        if (whole.isEmpty()) return emptyList()
        val words = whole.split(' ')
        return all.map { one ->
            val together = rank(one, whole)
            // Its words apart come after those that have them together.
            one to if (together == NONE && words.size > 1) words.maxOf { rank(one, it) }.let { if (it == NONE) it else it + ANYWHERE + 1 } else together
        }.filter { it.second != NONE }.sortedBy { it.second }.take(limit).map { it.first }
    }

    private fun rank(one: Kaomoji, wanted: String): Int = one.phrases.withIndex().minOf { (i, phrase) ->
        when {
            phrase == " $wanted " -> if (i < one.phrases.lastIndex) 0 else 1
            " $wanted " in phrase -> 2
            phrase.startsWith(" $wanted") -> 3
            " $wanted" in phrase -> 4
            wanted.length > 1 && wanted in phrase -> ANYWHERE
            else -> NONE
        }
    }

    private const val ANYWHERE = 5
    private const val NONE = 100

    private val gaps = Regex("[^\\p{L}\\p{N}]+")
    internal fun fold(text: String): String = text.lowercase().replace("'", "").replace("’", "").replace(gaps, " ").trim()
}

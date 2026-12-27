package com.yapdictate.android.ime

import kotlin.math.min

/**
 * Finds the words somebody may have meant who left the vowels out: `rprt` is "report". Every word
 * is filed under its consonants, so all there is to do is look one entry up and check what's there.
 * The words themselves stay in the [GlideLexicon].
 */
internal class ConsonantIndex(private val lexicon: GlideLexicon) {
    class Match(val word: String, val prior: Double, /** How many of its letters were left out. */ val dropped: Int)

    /** A hash of the consonants, then which word it is. Sorted, so words with the same consonants sit together. */
    private val entries = LongArray(lexicon.size) { (hash(lexicon.words[it]).toLong() shl 32) or it.toLong() }.apply { sort() }

    /**
     * The words [typed] is short for: every letter of it is in the word, in order, and what the
     * word has besides is vowels and the second of a double letter.
     */
    fun matches(typed: String): List<Match> {
        val found = ArrayList<Match>()
        eachAlike(typed) { word ->
            val dropped = dropped(lexicon.words[word], typed)
            if (dropped >= 0) found += Match(lexicon.words[word], lexicon.prior[word].toDouble(), dropped)
        }
        return found
    }

    /** Whether [word] is one, whatever its case. Not "can't" for "cant". */
    fun contains(word: String): Boolean {
        var found = false
        eachAlike(word) { if (lexicon.words[it].equals(word, ignoreCase = true)) found = true }
        return found
    }

    private inline fun eachAlike(word: String, visit: (Int) -> Unit) {
        val key = hash(word).toLong() shl 32
        var at = entries.binarySearch(key).let { if (it < 0) -it - 1 else it }
        while (at < entries.size && entries[at] < key + (1L shl 32)) visit(entries[at++].toInt())
    }

    companion object {
        fun isVowel(letter: Char): Boolean = letter == 'a' || letter == 'e' || letter == 'i' || letter == 'o' || letter == 'u'

        /** The same for a word and for every short form of it that's understood. */
        private fun hash(word: String): Int {
            var value = 17
            var last = ' '
            for (ch in word) {
                val letter = ch.lowercaseChar()
                if (letter !in 'a'..'z') continue
                // A vowel only counts where the word begins with it, and a double letter once.
                if (last != ' ' && (isVowel(letter) || letter == last)) continue
                value = value * 31 + (letter - 'a' + 1)
                last = letter
            }
            return value and Int.MAX_VALUE
        }

        /** How many letters of [word] are missing from [typed]; -1 when it isn't short for it. */
        fun dropped(word: String, typed: String): Int {
            var next = 0
            var dropped = 0
            var last = ' '
            for (ch in word) {
                val letter = ch.lowercaseChar()
                if (letter !in 'a'..'z') continue
                if (next < typed.length && typed[next] == letter) next++
                else if (isVowel(letter) || letter == last) dropped++
                else return -1
                last = letter
            }
            return if (next == typed.length) dropped else -1
        }
    }
}

/**
 * What one word says about the next: how much cheaper it makes it, in the units of
 * [GlideLexicon.prior]. The language's habits ([GlidePairs]) where they were counted, and otherwise
 * which kind of word comes after which: after "you" something is done, and after "the" there's a thing.
 *
 * It remembers the words it was asked about, so make a new one for each sentence.
 */
internal class WordContext(private val pairs: GlidePairs) {
    private val followers = HashMap<String, Map<String, Double>>()

    /**
     * All in lowercase. [previous] is null where a sentence begins. [earlier] is the word before that,
     * where it's known: after "should I" it's "come" and not "came", and after "have you" it's "seen".
     */
    fun bonus(word: String, previous: String?, earlier: String? = null): Double {
        // A sentence begins with who it's about, with a question, or with what is to be done.
        if (previous == null) return if (word in OPENERS) 0.6 else if (word in VERBS) 1.0 else 0.0
        val counted = followers.getOrPut(previous) { pairs.followers(previous) }[word] ?: 0.0
        return min(counted, 4.0) * FOLLOWER_WEIGHT + kindBonus(word, previous, earlier)
    }

    private fun kindBonus(word: String, previous: String, earlier: String?): Double {
        val isThing = word in NOUNS
        // "Feels", "brings": nothing that comes after "the", and only he, she or it does it.
        val isDoneByOne = word.endsWith('s') && word.dropLast(1).let { it in VERBS && it !in NOUNS }
        return when {
            previous in TAKES_VERB -> when {
                word in VERBS || word == "not" || word == "never" -> KIND_BONUS
                previous == "to" && word in DETERMINERS -> KIND_BONUS / 2
                else -> 0.0
            }
            previous in SUBJECTS && word in PERSONS -> -KIND_PENALTY / 2
            word in PARTICIPLES && (previous in HAVING || earlier in HAVING && (previous in SUBJECTS || previous in ANYBODY)) -> KIND_BONUS
            earlier in ASKING && previous in SUBJECTS -> if (word in VERBS) KIND_BONUS else if (word in PASTS) -KIND_PENALTY else 0.0
            isDoneByOne && previous in SUBJECTS -> if (previous in ONE) KIND_BONUS else -KIND_PENALTY
            previous in SUBJECTS -> if (word in VERBS || word in HELPERS || word in PASTS) KIND_BONUS else 0.0
            // "Just got back": it's over.
            previous == "just" -> if (word in PASTS) KIND_BONUS else 0.0
            previous in DETERMINERS -> {
                val cannotFollow = word in VERBS && !isThing || word in HELPERS || word in SUBJECTS ||
                    word in DETERMINERS || word in PREPOSITIONS || word in PASTS || word in ASIDES || isDoneByOne
                if (cannotFollow) -KIND_PENALTY else 0.0
            }
            // Nobody "is come", and nobody "is him".
            previous in BEING -> if (word in PERSONS || word in VERBS && !isThing) -KIND_PENALTY else 0.0
            previous in PREPOSITIONS || previous in VERBS && previous !in NOUNS -> when {
                word in DETERMINERS || word in OBJECTS -> KIND_BONUS / 2
                word in HELPERS || word in VERBS && !isThing -> -KIND_PENALTY / 2
                else -> 0.0
            }
            else -> 0.0
        }
    }

    companion object {
        /** How much of a counted habit is taken at its word. */
        private const val FOLLOWER_WEIGHT = 0.8
        private const val KIND_BONUS = 1.3
        private const val KIND_PENALTY = 1.6

        private fun words(text: String): Set<String> = text.split(' ', '\n').filterTo(HashSet()) { it.isNotBlank() }

        private val OPENERS = words(
            "i can could will would what when where why how who are is do did have we you please thanks hello hey hi yes no it the let sorry should the just",
        )
        private val SUBJECTS = words("i you we they he she it who that there")
        private val OBJECTS = words("me you him her it us them this that")
        private val DETERMINERS = words("the a an my your his her our their this that these those some any every each no")
        private val HELPERS = words(
            """am is are was were be been can could will would should may might must do does did have has had can't couldn't won't wouldn't
            shouldn't don't didn't doesn't isn't aren't wasn't weren't haven't hasn't hadn't""",
        )
        private val TAKES_VERB = words(
            """to can could will would should may might must shall do did does can't couldn't won't wouldn't shouldn't don't didn't doesn't
            cannot let's please i'll you'll we'll they'll he'll she'll i'd not never""",
        )
        private val ASKING = words("can could will would shall should may might must do does did can't couldn't won't wouldn't shouldn't don't didn't doesn't")
        private val HAVING = words("have has had haven't hasn't hadn't i've you've we've they've")
        private val PARTICIPLES = words(
            "been done gone got had seen heard made taken given told left found lost met paid sent bought brought finished started forgotten eaten written",
        )
        private val ANYBODY = words("anyone anybody someone somebody everyone everybody nobody")
        private val BEING = words("am is are was were i'm you're we're they're he's she's it's")
        private val ONE = words("he she it who that")
        private val PERSONS = words("me him us them")
        /** What never comes between "the" and its thing. */
        private val ASIDES = words("now then when how why where here there again soon never please thanks today tonight tomorrow yesterday anyone someone everyone")
        private val PREPOSITIONS = words(
            "of in on at for with from by about into over under after before between through without against during near around until",
        )
        private val VERBS = words(
            """be have do say get make go know take see come think look want give use find tell ask work seem feel try leave call need become
            put mean keep let begin help talk turn start show hear play run move live believe hold bring write sit stand lose pay meet
            include learn change understand watch follow stop speak read spend grow open walk win teach offer remember love consider buy
            wait serve die send build stay fall cut reach kill remain suggest raise pass sell require decide pull check finish join order
            share book cancel confirm finalize review update fix drop pick grab eat drink drive reply respond answer email text
            print schedule reschedule submit sign add remove delete save close forget hope wish like hate miss thank discuss invite visit
            travel sleep wake cook clean wash wear plan post push charge borrow lend return arrive catch explain describe prepare""",
        )
        private val NOUNS = words(
            """say look use work call change help play run move start show talk turn try need hope love order share book review update fix drop pick
            drink drive reply answer email text print schedule sign wish plan post visit travel sleep return charge offer stop walk win cut
            stay watch read pass wait close finish""",
        )
        private val PASTS = words(
            """said got made went knew took saw came thought looked wanted gave used found told asked worked felt tried left called needed put
            kept let began helped talked started showed heard played ran moved lived brought wrote sat lost paid met sent built stayed bought
            finished forgot missed loved read spent""",
        )
    }
}

/** The short forms everybody knows, and the ones that are to stay as they are. */
internal object ShortForms {
    /** What [short] may stand for, likeliest first. Empty for one that isn't known. */
    fun expansions(short: String): List<String> = TABLE[short].orEmpty()

    /** Written short because that's how they're read. */
    val KEPT = setOf(
        "lol", "lmao", "rofl", "smh", "wtf", "omg", "ngl", "btw", "tbh", "tbf", "idk", "idc", "brb", "nvm", "lmk", "hbu", "wbu", "wyd",
        "ttyl", "gtg", "g2g", "np", "gg", "gm", "gn", "hth", "iirc", "imo", "imho", "fyi", "asap", "rsvp", "diy", "faq", "tldr", "ftw",
        "jk", "dm", "dms", "tv", "pc", "dj", "dvd", "cd", "cv", "hr", "pr", "pdf", "html", "css", "sql", "sdk", "nft", "xml", "gpt",
        "llm", "mp", "vpn", "url", "mr", "mrs", "ms", "dr", "jr", "sr", "st", "vs", "hmm", "mm", "mmm", "shh", "psst", "pfft", "brr",
        "grr", "zzz", "tsk", "nth", "phd", "bff", "bffs", "nyc", "sf", "dc", "bbq", "gps", "sms", "xl", "xs", "ps", "nb", "etc", "www",
        "http", "https", "pm", "atm", "ac", "ad", "usd", "cc", "crm", "cnn", "iv", "er", "std", "tb", "bp", "lcd", "ssd",
        "hdd", "lte", "dns", "ssh", "tls", "qr", "png", "svg", "ppt", "ts", "py", "est", "pst", "tbc", "llc", "gst", "gp", "fml",
        "afk", "bbl", "bbs", "rv", "vw", "dvr", "ny", "un", "abs", "blt", "pb", "eg", "pps", "attn", "mtv", "psn", "crt", "ext",
    )

    /** After a number these are what it counts. */
    val UNITS = setOf(
        "am", "pm", "h", "hr", "hrs", "m", "min", "mins", "mn", "s", "sec", "secs", "ms", "d", "wk", "wks", "mo", "mos", "yr", "yrs",
        "k", "km", "cm", "mm", "ft", "in", "yd", "yds", "mi", "mph", "kph", "kmh", "kg", "g", "mg", "lb", "lbs", "oz", "l", "ml",
        "kb", "mb", "gb", "tb", "kw", "kwh", "w", "v", "b", "bn", "c", "f", "x", "st", "nd", "rd", "th", "pts", "px", "pt", "hp",
    )

    /** After one of these a letter is a letter: "plan b", "vitamin c". */
    val LABELS = setOf(
        "plan", "vitamin", "option", "section", "part", "grade", "type", "team", "group", "gate", "class", "level", "room", "row", "side",
        "terminal", "block", "building", "unit", "letter", "exhibit", "hepatitis", "answer", "question", "point", "version", "drive", "line",
    )

    /** Words that only lack their apostrophe, and are nothing else without it. */
    val CONTRACTIONS = listOf(
        "I'm", "I've", "don't", "can't", "won't", "didn't", "doesn't", "isn't", "aren't", "wasn't", "weren't", "hasn't", "haven't",
        "hadn't", "couldn't", "wouldn't", "shouldn't", "mustn't", "you're", "they're", "that's", "what's", "here's", "there's",
        "where's", "you've", "they've", "we've", "you'll", "they'll", "it'll", "you'd", "they'd", "could've", "would've", "should've", "ain't",
    ).associateBy { it.lowercase().replace("'", "") }

    private val TABLE: Map<String, List<String>> = """
        u:you|r:are|n:and|w:with|b:be|c:see|y:why,yes|t:to,the|ur:your,you're|yr:your,year
        tm:tomorrow,time|tmr:tomorrow|tmrw:tomorrow|tmw:tomorrow|2moro:tomorrow|tn:tonight|tnt:tonight|2nite:tonight
        td:today|tdy:today|2day:today|yd:yesterday|yst:yesterday|mg:morning|mrng:morning
        wk:week,work|wknd:weekend|hrs:hours|mt:meeting,meet|mtg:meeting|mtgs:meetings|rn:right now
        th:the|tt:that|ths:this|thy:they|wt:what,wait|wh:which|wr:where,wear|wn:when|hw:how|bc:because|cuz:because|bcz:because
        bf:before,boyfriend|gf:girlfriend|b4:before|ab:about|ag:again|w/:with|w/o:without|bw:between|sm:some|sn:soon,seen|hs:his,has|mv:move,movie|shp:shop|hm:home,him|ltr:later,letter|fn:fun,fine|lv:love,leave
        nw:now,new|nv:never|lt:let,late|fr:for,free|fm:from|gd:good|gt:get,got|gv:give|kn:know|lk:like,look|mk:make|nd:and,need
        sd:said|sh:she,should|shd:should|wd:would|wl:will|hv:have|hd:had|vr:very|rl:really|rlly:really
        pl:please|pls:please|plz:please|tx:thanks|thx:thanks|thnx:thanks|ty:thank you|sry:sorry|srry:sorry
        msg:message|ppl:people|pj:project|dl:deadline,download|qn:question|rmbr:remember
        bday:birthday|prob:probably|probs:probably|prolly:probably|def:definitely|obv:obviously|esp:especially
        gr8:great|l8r:later|l8:late|2gether:together|sum1:someone|any1:anyone|every1:everyone|no1:no one|omw:on my way|wru:where are you|hru:how are you
    """.trim().split('|', '\n').associate { entry ->
        val (short, texts) = entry.trim().split(':', limit = 2)
        short to texts.split(',')
    }
}

/** Which guesses change what is meant when they're wrong: a name, a time, a "not". */
internal object WordWeight {
    fun changesMeaning(text: String): Boolean = text.split(' ').any { word ->
        val lower = word.lowercase()
        // "I'm" has a capital and is nobody.
        isNegation(lower) || lower in TIMES || word[0].isUpperCase() && word != "I" && !word.startsWith("I'") && word != "OK"
    }

    fun isName(text: String): Boolean = text[0].isUpperCase() && text != "I" && !text.startsWith("I'") && text != "OK" && text.lowercase() !in TIMES

    fun isNegation(text: String): Boolean = text.split(' ').any { it.lowercase() in NEGATIONS || it.endsWith("n't") }

    /** Words nobody is to find in their message without having typed them. */
    fun isCoarse(word: String): Boolean = word.lowercase() in COARSE

    private val NEGATIONS = setOf("no", "not", "never", "none", "nothing", "nobody", "nowhere", "neither", "nor", "without", "cannot")

    private val TIMES = setOf(
        "today", "tonight", "tomorrow", "yesterday", "morning", "noon", "afternoon", "evening", "night", "midnight", "weekend",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
        "second", "seconds", "minute", "minutes", "hour", "hours", "day", "days", "week", "weeks", "month", "months", "year", "years",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "twenty", "thirty", "forty",
        "fifty", "half", "quarter", "hundred", "thousand", "before", "after",
    )

    private val COARSE = setOf(
        "shit", "shits", "shitty", "bullshit", "fuck", "fucks", "fucked", "fucking", "fucker", "bitch", "bitches", "slut", "sluts",
        "whore", "whores", "cock", "cocks", "dick", "dicks", "ass", "asses", "asshole", "assholes", "bastard", "bastards", "cunt",
        "piss", "pissed", "tits", "penis", "vagina", "porn", "rape", "raped", "nigger", "fag", "faggot", "damn", "crap", "boobs", "boob",
        "nude", "nudes", "sexy", "horny", "orgasm", "erection",
    )
}

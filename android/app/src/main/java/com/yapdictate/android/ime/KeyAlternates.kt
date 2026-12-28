package com.yapdictate.android.ime

/** What holding a key offers, and what flicking it down types. */
internal object KeyAlternates {
    private val letters: Map<Char, List<String>> = mapOf(
        'a' to "àáâäæãåā", 'c' to "çćč", 'e' to "éèêëēėę", 'i' to "íìîïīį", 'l' to "ł", 'n' to "ñń", 'o' to "óòôöõøōœ",
        's' to "ßśš", 'u' to "úùûüū", 'y' to "ýÿ", 'z' to "žźż",
    ).mapValues { (_, all) -> all.map { it.toString() } }

    private val marks: Map<Char, List<String>> = mapOf(
        'd' to listOf("$"), 'f' to listOf("&"), 'g' to listOf("-"), 'h' to listOf("+"), 'j' to listOf("("), 'k' to listOf(")"),
        'x' to listOf("*"), 'v' to listOf(":"), 'b' to listOf(";"), 'm' to listOf("?"),
        '0' to listOf("°", "ⁿ"), '1' to listOf("½", "⅓", "¼"), '2' to listOf("⅔", "²"), '3' to listOf("¾", "³"),
        '-' to listOf("–", "—", "•"), '/' to listOf("\\"), '$' to listOf("€", "£", "¥", "₹", "¢", "₩"), '&' to listOf("§"),
        '"' to listOf("“", "”", "„", "«", "»"), '\'' to listOf("‘", "’", "`"), '?' to listOf("¿", "‽"), '!' to listOf("¡"),
        '(' to listOf("[", "{", "<"), ')' to listOf("]", "}", ">"), '+' to listOf("±", "×", "÷"), '*' to listOf("★", "†"), '%' to listOf("‰"),
    )

    /** For holding [key], the first being what you get without sliding. Digits and signs that go with the place are in [LetterLayout]. */
    fun of(key: Char, upper: Boolean = false): List<String> {
        val own = letters[key].orEmpty().map { if (!upper || it == "ß") it else it.uppercase() }
        return own + marks[key].orEmpty()
    }

    val domains = listOf(".com", ".net", ".org", ".edu", ".io", ".co.uk")

    /**
     * Whether a finger that went [dx], [dy] from where it came down was flicking the key: straight
     * down, further than a wobble and short of the next row, which a swipe would be on its way to.
     */
    fun isFlick(dx: Float, dy: Float, dp: Float, row: Float): Boolean = dy >= 18 * dp && dy < row * 0.95f && kotlin.math.abs(dx) <= dy * 0.7f
}

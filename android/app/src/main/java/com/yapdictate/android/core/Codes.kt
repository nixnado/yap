package com.yapdictate.android.core

import com.yapdictate.android.yapper.YapperShare
import java.net.URI
import java.net.URLDecoder

/** What a QR code is for. It only ever says so: nothing in one is opened until you tap it. */
sealed interface Code {
    /** What the button for it says. */
    val label: String
    val raw: String

    /** [host] is where it really leads, whatever the rest of the address looks like. */
    data class Web(override val raw: String, val host: String) : Code { override val label get() = "Open $host" }
    data class Pay(override val raw: String, val to: String?) : Code { override val label get() = if (to == null) "Pay" else "Pay $to" }
    data class Wifi(override val raw: String, val name: String, val password: String?) : Code { override val label get() = "Join $name" }
    /** Somebody's alo ID, checked: whoever holds the key in it signed it. */
    data class Id(override val raw: String, val share: YapperShare) : Code { override val label get() = "Add ${share.card.name}" }
    data class Words(override val raw: String) : Code { override val label get() = "Copy “${raw.replace(Regex("\\s+"), " ").trim().let { if (it.length > 24) it.take(23) + "…" else it }}”" }

    companion object {
        fun of(text: String?): Code? {
            val raw = text?.trim()?.takeIf { it.isNotEmpty() && it.length <= 4_000 } ?: return null
            if (YapperShare.isLink(raw)) runCatching { YapperShare.of(raw) }.onSuccess { return Id(raw, it) }
            val scheme = raw.substringBefore(':', "").lowercase()
            return when (scheme) {
                "http", "https" -> host(raw)?.let { Web(raw, it) } ?: Words(raw)
                "upi" -> Pay(raw, payee(raw))
                "wifi" -> wifi(raw) ?: Words(raw)
                else -> Words(raw)
            }
        }

        private fun host(raw: String): String? = runCatching { URI(raw.replace(" ", "%20")).host }.getOrNull()?.lowercase()?.removePrefix("www.")?.takeIf { '.' in it }

        private fun payee(raw: String): String? {
            val asked = raw.substringAfter('?', "").split('&').associate { it.substringBefore('=').lowercase() to it.substringAfter('=', "") }
            val name = asked["pn"]?.takeIf { it.isNotBlank() } ?: asked["pa"] ?: return null
            return runCatching { URLDecoder.decode(name, "UTF-8") }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }?.take(40)
        }

        /** WIFI:S:name;T:WPA;P:password;; with a backslash before any of \ ; , : " that's meant as it is. */
        private fun wifi(raw: String): Wifi? {
            val parts = HashMap<String, String>()
            val part = StringBuilder()
            var escaped = false
            fun close() { val s = part.toString(); part.clear(); val at = s.indexOf(':'); if (at > 0) parts.putIfAbsent(s.substring(0, at).uppercase(), s.substring(at + 1)) }
            for (c in raw.drop("WIFI:".length)) {
                if (escaped) { part.append(c); escaped = false } else if (c == '\\') escaped = true else if (c == ';') close() else part.append(c)
            }
            close()
            val name = parts["S"]?.takeIf { it.isNotEmpty() } ?: return null
            return Wifi(raw, name, parts["P"]?.takeIf { it.isNotEmpty() && !parts["T"].equals("nopass", ignoreCase = true) })
        }
    }
}

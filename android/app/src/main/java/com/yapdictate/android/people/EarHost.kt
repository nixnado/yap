package com.yapdictate.android.people

import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.answerThrough
import com.yapdictate.android.gestures.EarTalk
import com.yapdictate.android.service.YapHaptic

/** What's the same wherever a conversation is up: in the app, and over the keyboard. */
internal abstract class EarHost(protected val app: YapApplication) : EarTalk.Host {
    /** The chat you've picked to answer in, if you have. */
    var picked: ChatLink? = null

    private fun through(who: YapPerson): ChatLink? = answerThrough(app.waysTo(who), app.people.messages(who.id).value, picked, app.chats::canReply)

    /** You were writing something to them already. */
    abstract fun hasDraft(who: YapPerson): Boolean

    override fun fresh(who: YapPerson): List<YapMessage> = app.fresh.of(who.id, app.people.messages(who.id).value)
    override fun heard(who: YapPerson, messages: List<YapMessage>) = app.fresh.heard(who.id, messages)
    override fun buzz(who: YapPerson): Long = (app.people.find(who.id) ?: who).buzz?.let { app.haptics.play(it) } ?: 0
    override fun written(raw: String): String = app.repository.formatDictation(raw)
    override fun sendsItself(who: YapPerson): Boolean = app.repository.settings.value.earSends && !hasDraft(who) && through(who)?.let(app.chats::canReply) == true

    override fun send(who: YapPerson, text: String): Boolean {
        val sent = through(who)?.let { app.chats.reply(who, it, text) } == true
        if (sent) app.haptics.dictationLanded() else {
            app.haptics.play(YapHaptic.WOBBLE)
            say("It didn't go. It's waiting in the message bar.")
        }
        return sent
    }
}

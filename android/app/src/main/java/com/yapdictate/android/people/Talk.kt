package com.yapdictate.android.people

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

/** Where you can write to them: their chats in other apps, and alo itself where it's on. */
internal fun YapApplication.waysTo(who: YapPerson): List<ChatLink> = who.ways(repository.settings.value.nearChats)

/** Everything said with somebody, the oldest first: what their apps' notifications said, and what went from alo to alo. */
internal fun YapApplication.talkWith(id: String): Flow<List<YapMessage>> {
    val theirs = people.people.map { all -> all.firstOrNull { it.id == id }?.ids?.firstOrNull()?.key }.distinctUntilChanged()
    return combine(people.messages(id), near.messagesOf(theirs), ::together)
}

private fun together(there: List<YapMessage>, here: List<YapMessage>): List<YapMessage> = if (here.isEmpty()) there else (there + here).sortedBy { it.atMillis }

@Composable
internal fun rememberTalk(app: YapApplication, id: String): List<YapMessage> {
    val said by remember(id) { app.talkWith(id) }.collectAsState(app.people.messages(id).value)
    return said
}

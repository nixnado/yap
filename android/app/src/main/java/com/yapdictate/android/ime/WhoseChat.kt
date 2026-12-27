package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.ChatLinking
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.id
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.people.appName
import com.yapdictate.android.yap

/** What there is to say about whose chat it is, in the People drawer. */
internal sealed interface Whose {
    /** Who is [chat] with? */
    data class Who(val chat: ChatLink, val people: List<YapPerson>) : Whose
    /** Which of [chats] is with [who]? */
    data class Which(val who: YapPerson, val chats: List<ChatLink>) : Whose
    /** Nobody's, and you may not be in any of them. */
    data class Loose(val chats: List<ChatLink>) : Whose
    data class Done(val linked: YapInputMethodService.Linked) : Whose
}

@Composable
internal fun rememberWhose(ime: YapInputMethodService): Whose? {
    val app = ime.yap
    val people by app.people.people.collectAsState()
    val seen by app.chats.seen.collectAsState()
    val apart by app.chats.apart.collectAsState()
    val settings by app.repository.settings.collectAsState()
    if (!settings.peopleChats || settings.privacyLockEnabled) return null
    val here = ime.appName
    val who = ime.person
    val chat = ime.stranger
    ime.linked?.let { return Whose.Done(it) }
    return remember(people, seen, apart, here, who?.id, chat) {
        when {
            who != null -> ChatLinking.which(who, here, chat, people, seen, apart).takeIf { it.isNotEmpty() }?.let { Whose.Which(who, it) }
            chat != null -> Whose.Who(chat, ChatLinking.who(chat, people, apart))
            else -> {
                val taken = people.flatMap { p -> p.chats.map { it.id } }.toSet()
                // Those you can answer: the rest are more likely to be something that only sends.
                seen.filter { it.link.app == here && it.link.id !in taken && !app.chats.isLeft(it.link) }.sortedByDescending { it.answers == true }.take(6).map { it.link }
                    .takeIf { it.isNotEmpty() }?.let { Whose.Loose(it) }
            }
        }
    }
}

/** Says it in one tap, and takes it back in another. */
@Composable
internal fun WhoseCard(ime: YapInputMethodService, whose: Whose) {
    val colors = MaterialTheme.colorScheme
    val asks = whose !is Whose.Loose
    val back = if (asks) colors.primaryContainer else colors.surfaceContainerHigh
    val ink = if (asks) colors.onPrimaryContainer else colors.onSurface
    Surface(Modifier.fillMaxWidth().padding(horizontal = 10.dp), carved(24.dp), back, ink) {
        AnimatedContent(
            whose, contentKey = { it::class }, label = "whose",
            transitionSpec = { (scaleIn(springy(dampingRatio = 0.7f, stiffness = 480f), 0.9f) + fadeIn()) togetherWith (scaleOut(targetScale = 0.94f) + fadeOut()) }
        ) { now ->
            when (now) {
                is Whose.Who -> Asking(ime, now.chat.app, "Who is ${now.chat.title}?", "Not now", { ime.askWhose(null) }) {
                    val likely = now.people.firstOrNull()?.takeIf { ChatLinking.likeness(now.chat, it) != null }
                    if (likely != null) item(key = likely.id) { Someone(ime, likely, likely.name) { ime.thisIs(now.chat, likely) } }
                    item(key = "new") {
                        Pick("Someone new", { ime.thisIs(now.chat, null) }) {
                            ShapeBadge(11, colors.onPrimaryContainer, 42.dp) { Icon(Icons.Rounded.Add, null, Modifier.size(22.dp), tint = colors.primaryContainer) }
                        }
                    }
                    items(now.people.filter { it.id != likely?.id }, key = { it.id }) { p -> Someone(ime, p, p.name) { ime.thisIs(now.chat, p) } }
                }
                is Whose.Which -> Asking(ime, now.chats.first().app, "Which chat is ${now.who.name}'s?", "None of these", { ime.yap.haptics.keyTick(); ime.yap.chats.notWith(now.who, now.chats) }) {
                    items(now.chats, key = { it.id }) { c -> ChatChip(c, ink, back) { ime.thisIs(c, now.who) } }
                }
                is Whose.Loose -> Asking(ime, now.chats.first().app, "In a chat with one of them?", null, {}) {
                    items(now.chats, key = { it.id }) { c -> ChatChip(c, colors.secondaryContainer, colors.onSecondaryContainer) { ime.askWhose(c) } }
                }
                is Whose.Done -> Row(Modifier.padding(start = 12.dp, end = 6.dp).heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
                    AppIcon(now.linked.chat.app, 24.dp)
                    val name = now.linked.who.name
                    Text(
                        if (now.linked.chat.title == name) "$name is in People" else "${now.linked.chat.title} is $name", Modifier.weight(1f).padding(horizontal = 10.dp),
                        style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                    TextButton(ime::takeBackLink, colors = ButtonDefaults.textButtonColors(contentColor = ink)) { Text("Undo") }
                }
            }
        }
    }
}

@Composable
private fun Asking(ime: YapInputMethodService, app: String, question: String, no: String?, onNo: () -> Unit, choices: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) {
    val ink = androidx.compose.material3.LocalContentColor.current
    Column(Modifier.padding(top = 6.dp, bottom = 10.dp)) {
        Row(Modifier.padding(start = 12.dp, end = 6.dp).heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
            AppIcon(app, 22.dp)
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                Text(question, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text("In ${appName(ime, app)}", style = MaterialTheme.typography.labelSmall, color = ink.copy(alpha = 0.75f), maxLines = 1)
            }
            if (no != null) TextButton(onNo, colors = ButtonDefaults.textButtonColors(contentColor = ink)) { Text(no) }
        }
        LazyRow(Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 10.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), content = choices)
    }
}

@Composable
private fun Someone(ime: YapInputMethodService, person: YapPerson, name: String, onClick: () -> Unit) {
    val settings by ime.yap.repository.settings.collectAsState()
    Pick(name, onClick) { PersonBadge(person, settings.look, 42.dp) }
}

@Composable
private fun Pick(name: String, onClick: () -> Unit, badge: @Composable () -> Unit) = Column(
    Modifier.width(68.dp).clip(carved(18.dp)).clickable(onClick = onClick).padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally
) {
    badge()
    Text(name, Modifier.padding(top = 2.dp, start = 2.dp, end = 2.dp), style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun ChatChip(chat: ChatLink, back: androidx.compose.ui.graphics.Color, ink: androidx.compose.ui.graphics.Color, onClick: () -> Unit) =
    Surface(onClick, shape = CircleShape, color = back, contentColor = ink) {
        Text(chat.title, Modifier.widthIn(max = 200.dp).padding(horizontal = 16.dp, vertical = 11.dp), style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }

/** Somebody you haven't added, in place of the People button: tap it to say who it is. */
@Composable
internal fun StrangerBadge(chat: ChatLink, size: Dp) {
    val colors = MaterialTheme.colorScheme
    val initial = chat.title.trim().removePrefix("@").let { if (it.isEmpty()) "?" else it.substring(0, it.offsetByCodePoints(0, 1)).uppercase() }
    Box {
        ShapeBadge(11, colors.secondaryContainer, size) { Text(initial, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.ExtraBold, color = colors.onSecondaryContainer, maxLines = 1) }
        ShapeBadge(11, colors.primary, 13.dp, Modifier.align(Alignment.BottomEnd).offset(x = 3.dp, y = 2.dp)) { Icon(Icons.Rounded.Add, null, Modifier.size(11.dp), tint = colors.onPrimary) }
    }
}

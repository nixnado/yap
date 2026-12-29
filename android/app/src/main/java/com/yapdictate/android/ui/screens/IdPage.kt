package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.mesh.MeshStatus
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.QrCode
import com.yapdictate.android.ui.components.RibbonButton
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.ui.theme.paper
import com.yapdictate.android.yap
import com.yapdictate.android.yapper.MacIs
import com.yapdictate.android.yapper.MacTrouble
import com.yapdictate.android.yapper.YapperBadge
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperContact
import com.yapdictate.android.yapper.YapperFailure
import com.yapdictate.android.yapper.YapperMac
import com.yapdictate.android.yapper.YapperMe
import com.yapdictate.android.yapper.YapperName
import com.yapdictate.android.yapper.YapperRecovery
import com.yapdictate.android.yapper.YapperShare
import com.yapdictate.android.yapper.YapperTrust
import com.yapdictate.android.yapper.link
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// ---------- what a card looks like ----------

internal fun cardColour(color: Int) = Color(YapperCard.palette[color.coerceIn(YapperCard.palette.indices)])
private val dark = Color(0xFF16131C)
/** White or nearly black, whichever is easier to read on it. */
internal fun inkOn(colour: Color): Color { val l = colour.luminance(); return if (1.05f / (l + 0.05f) >= (l + 0.05f) / (dark.luminance() + 0.05f)) Color.White else dark }

/** The picture of somebody's key. It's the same on both phones, so it's what to look at when you aren't sure. */
@Composable
internal fun KeyPicture(badge: YapperBadge, size: Dp, modifier: Modifier = Modifier) {
    val one = Color.hsv(badge.hue * 360, 0.72f, 0.62f); val two = Color.hsv(badge.secondHue * 360, 0.62f, 0.86f)
    Canvas(modifier.size(size).background(Color.White, carved(if (size > 60.dp) 16.dp else 12.dp)).semantics { contentDescription = "The picture of this alo ID" }) {
        val edge = this.size.minDimension * 0.17f
        val cell = (this.size.minDimension - 2 * edge) / YapperBadge.SIDE
        badge.cells.forEachIndexed { i, on ->
            val x = i % YapperBadge.SIDE; val y = i / YapperBadge.SIDE
            if (on) drawRoundRect(if (minOf(x, YapperBadge.SIDE - 1 - x) == 1) two else one, Offset(edge + x * cell, edge + y * cell), Size(cell + 0.5f, cell + 0.5f), CornerRadius(cell * 0.22f))
        }
    }
}

/** A card as it's held out to somebody. Its code is always dark on white, or a camera can't read it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun CardFace(name: String, line: String, color: Int, badge: YapperBadge?, code: String?, modifier: Modifier = Modifier) {
    val colour = cardColour(color); val ink = inkOn(colour)
    Surface(modifier.fillMaxWidth(), carved(36.dp), colour, ink) {
        Column(Modifier.padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth().padding(start = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).padding(end = 12.dp)) {
                    Text(name.ifBlank { "Your name" }, style = MaterialTheme.typography.headlineMediumEmphasized, color = if (name.isBlank()) ink.copy(alpha = 0.55f) else ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (line.isNotBlank()) Text(line, Modifier.padding(top = 2.dp), style = MaterialTheme.typography.bodyLarge, color = ink.copy(alpha = 0.85f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                if (badge != null) KeyPicture(badge, 48.dp)
            }
            if (code != null) Box(Modifier.padding(top = 16.dp).widthIn(max = 340.dp).fillMaxWidth().background(Color.White, carved(26.dp)).padding(24.dp)) {
                QrCode(code, "The code of your alo ID", lerp(Color.Black, colour, 0.22f), Modifier.fillMaxWidth())
            }
        }
    }
}

@Composable
private fun Colours(chosen: Int, onPick: (Int) -> Unit) {
    val names = listOf("Blue", "Gold", "Green", "Teal", "Coral", "Violet", "Plum", "Stone")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        YapperCard.palette.indices.forEach { i ->
            val colour = cardColour(i)
            Box(
                Modifier.size(38.dp).then(if (i == chosen) Modifier.border(3.dp, MaterialTheme.colorScheme.onSurface, CircleShape) else Modifier).padding(5.dp).clip(CircleShape).background(colour)
                    .clickable(role = Role.RadioButton) { onPick(i) }.semantics { contentDescription = names[i]; selected = i == chosen },
                contentAlignment = Alignment.Center
            ) { if (i == chosen) Icon(Icons.Rounded.Check, null, Modifier.size(16.dp), tint = inkOn(colour)) }
        }
    }
}

// ---------- the page ----------

/** What came of asking the Mac who it is. */
private sealed interface Looked {
    data object NoMac : Looked
    data object Asking : Looked
    data class Found(val who: MacIs) : Looked
    data class Not(val trouble: MacTrouble) : Looked
}

/** Your own alo ID: the card you hand to people, who you've had one from, and how not to lose it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun IdPage(activity: MainActivity, resumeTick: Int, onBack: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val colors = MaterialTheme.colorScheme
    val me by desk.me.collectAsState()
    val sync by app.repository.syncState.collectAsState()
    var asked by remember { mutableIntStateOf(0) }
    var mac by remember { mutableStateOf<Looked>(if (sync.isPaired) Looked.Asking else Looked.NoMac) }
    val mine = me?.card
    LaunchedEffect(mine?.id, resumeTick, asked, sync.token, me == null) {
        if (me == null || me?.isUnreadable == true) return@LaunchedEffect
        if (!sync.isPaired) { mac = Looked.NoMac; return@LaunchedEffect }
        if (mac !is Looked.Found) mac = Looked.Asking
        mac = try {
            val who = withContext(Dispatchers.IO) { desk.mac.look() }
            if (who == MacIs.Same) desk.keepInStep()
            Looked.Found(who)
        } catch (e: MacTrouble) { Looked.Not(e) } catch (e: YapperFailure) { Looked.NoMac }
    }
    var editing by remember { mutableStateOf(false) }
    if (editing && mine != null) EditDialog(activity, mine) { editing = false }

    Column(Modifier.fillMaxSize().background(colors.surface).paper().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            FilledTonalIconButton(onClick = onBack, shapes = IconButtonDefaults.shapes()) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") }
            Text("Your alo ID", Modifier.weight(1f).padding(horizontal = 14.dp), style = MaterialTheme.typography.headlineSmallEmphasized, color = colors.onSurface, maxLines = 1)
            if (mine != null) IconButton(onClick = { app.haptics.lightClick(); editing = true }) { Icon(Icons.Rounded.Edit, "Change your card", tint = colors.onSurfaceVariant) }
        }
        val now = me ?: return@Column
        if (now.isUnreadable) {
            val scope = rememberCoroutineScope()
            return@Column Quiet("Your alo ID can't be read", "The file is there, and this phone can't open it. If you have a recovery kit, or your Mac has the same ID, start over and take it from there.", action = "Start over") { scope.launch { desk.attempt { desk.vault.startOver() } } }
        }
        AnimatedContent(mine != null, Modifier.weight(1f), transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "id") { has ->
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                if (has) Mine(activity, now, mac) { asked++ } else NoneYet(activity, mac) { asked++ }
            }
        }
    }
}

// ---------- none yet ----------

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun NoneYet(activity: MainActivity, mac: Looked, onAgain: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    var name by rememberSaveable { mutableStateOf("") }
    var line by rememberSaveable { mutableStateOf("") }
    var color by rememberSaveable { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var restoring by remember { mutableStateOf(false) }
    var another by rememberSaveable { mutableStateOf(false) }
    if (restoring) RestoreDialog(activity) { restoring = false }
    val found = ((mac as? Looked.Found)?.who as? MacIs.Somebody)?.card

    if (found != null && !another) {
        Text("Your Mac has one already. Use it here too, and you're the same person on both.", Modifier.padding(horizontal = 6.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
        CardFace(found.name, found.line, found.color, found.badge, null)
        RibbonButton("Use this one", Icons.Rounded.Laptop, Modifier.fillMaxWidth(), busy = busy) {
            busy = true
            scope.launch {
                if (desk.attempt { desk.mac.use(found) } != null) { app.haptics.play(YapHaptic.SPARKLE); app.emit("You're ${found.name} on both now") }
                busy = false
            }
        }
        TextButton(onClick = { another = true }) { Text("Make another one instead") }
        return
    }
    Text("A card that people scan to add you. There's no account, no number and no server: it's made on this phone and stays with you.", Modifier.padding(horizontal = 6.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
    if (mac is Looked.Asking) Row(Modifier.padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.5.dp)
        Text("Looking on your Mac", Modifier.padding(start = 12.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
    }
    // Making a second one by mistake is worse than being told twice.
    if (mac is Looked.Not) Fact(Icons.Rounded.Laptop, "Is there one on your Mac?", mac.trouble.message.orEmpty(), if (mac.trouble.kind == MacTrouble.Kind.PAIR_AGAIN) "Pair" else "Look again") {
        if (mac.trouble.kind == MacTrouble.Kind.PAIR_AGAIN) activity.showSettings("MacSync") else onAgain()
    }
    CardFace(name, line, color, null, null)
    Colours(color) { app.haptics.keyTick(); color = it }
    CardFields(name, line, { name = it }, { line = it })
    RibbonButton("Make my card", null, Modifier.fillMaxWidth(), enabled = YapperName.name(name).isNotEmpty(), busy = busy) {
        busy = true
        scope.launch {
            if (desk.attempt { desk.vault.create(name, line, color) } != null) app.haptics.play(YapHaptic.SPARKLE)
            busy = false
        }
    }
    TextButton(onClick = { restoring = true }) { Text("I have a recovery kit") }
}

@Composable
private fun CardFields(name: String, line: String, onName: (String) -> Unit, onLine: (String) -> Unit) {
    OutlinedTextField(name, { onName(it.take(YapperName.NAME)) }, Modifier.fillMaxWidth(), label = { Text("Your name") }, singleLine = true, shape = carved(20.dp), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words))
    OutlinedTextField(line, { onLine(it.take(YapperName.LINE)) }, Modifier.fillMaxWidth(), label = { Text("A line about you, if you like") }, singleLine = true, shape = carved(20.dp), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences))
}

// ---------- yours ----------

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Mine(activity: MainActivity, me: YapperMe, mac: Looked, onAgain: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    // It's briefly the empty page's while the two cross over.
    val card = me.card ?: return
    val share = me.share ?: return
    var opened by remember { mutableStateOf<String?>(null) }
    var kit by remember { mutableStateOf(false) }
    var erasing by remember { mutableStateOf(false) }
    if (kit) KitDialog(activity) { kit = false }
    if (erasing) AlertDialog(
        onDismissRequest = { erasing = false }, title = { Text("Delete your alo ID?") },
        text = { Text("It's deleted from this phone only, with the cards you've been given and what you wrote from alo to alo. Without your Mac or a recovery kit nobody can bring it back, and people have to add you again.") },
        confirmButton = { TextButton(onClick = { erasing = false; scope.launch { desk.attempt { desk.vault.erase(); app.near.erase() }; app.haptics.play(YapHaptic.UNDO) } }) { Text("Delete", color = colors.error) } },
        dismissButton = { TextButton(onClick = { erasing = false }) { Text("Cancel") } }
    )
    opened?.let { id -> me.book.contact(id)?.let { ContactDialog(activity, it) { opened = null } } }

    // As bright as it goes while the code is up: that's what the other camera has to read.
    DisposableEffect(Unit) {
        fun shine(how: Float) { activity.window.attributes = activity.window.attributes.apply { screenBrightness = how } }
        shine(1f)
        onDispose { shine(-1f) }
    }
    CardFace(card.name, card.line, card.color, card.badge, share.link)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        RibbonButton("Scan theirs", Icons.Rounded.QrCodeScanner, Modifier.weight(1f)) { activity.scanId() }
        Surface(onClick = { app.haptics.lightClick(); send(activity, share) }, shape = CircleShape, color = colors.secondaryContainer, contentColor = colors.onSecondaryContainer) {
            Row(Modifier.heightIn(min = 58.dp).padding(horizontal = 22.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Share, null, Modifier.size(20.dp))
                Text("Send", Modifier.padding(start = 10.dp), style = MaterialTheme.typography.titleMediumEmphasized)
            }
        }
    }
    Text("It has your name and your public keys, never your photo, your messages or your people. Whoever has it can pass it on.", Modifier.padding(horizontal = 6.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)

    val people by app.people.people.collectAsState()
    if (me.book.contacts.isNotEmpty()) YapSegmentedSection("Cards you have", Modifier.padding(top = 6.dp)) {
        me.book.sorted.forEach { c -> ContactRow(c, people.firstOrNull { p -> p.ids.any { it.key in c.allIds } }) { app.haptics.keyTick(); opened = c.id } }
    }
    NearSwitch(activity)
    YapSegmentedSection("So you don't lose it", Modifier.padding(top = 6.dp)) {
        OnYourMac(activity, mac, onAgain)
        Fact(Icons.Rounded.Key, "Recovery kit", "Nobody can reset this for you. If every device is gone, the kit is the only way back.", "Make one") { app.haptics.lightClick(); kit = true }
    }
    OutlinedButton(onClick = { erasing = true }, shapes = ButtonDefaults.shapes(), colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error)) { Text("Delete my alo ID") }
}

/** Chats from alo to alo, and how that's going. */
@Composable
private fun NearSwitch(activity: MainActivity) {
    val app = activity.yap
    val settings by app.repository.settings.collectAsState()
    val status by app.near.status.collectAsState()
    val ghost by app.ghost.status.collectAsState()
    val mayUse by app.mayUseNetwork.collectAsState()
    YapSegmentedSection("Chats", Modifier.padding(top = 6.dp)) {
        YapSegmentedSwitchRow(0, 1, "Write from alo to alo", "To people whose card you have, with no account and no server. It goes straight to them when you're both on the same Wi-Fi, and waits until then.", settings.nearChats) { on ->
            app.haptics.lightClick()
            if (on) activity.turnOnNearChats() else app.repository.updateSettings { it.copy(nearChats = false) }
        }
        val now = if (!settings.nearChats) null else when (status.trouble) {
            MeshStatus.Trouble.REMOVED -> "This phone was taken off the list of your devices, so nothing more goes to it."
            MeshStatus.Trouble.UNREADABLE, MeshStatus.Trouble.NOT_YOURS -> "The chats on this phone can't be opened."
            null -> if (!mayUse) "Android doesn't let alo find devices on your Wi-Fi. Turn that on in its settings." else if (ghost.isOn) "Ghost Mode is on, so nobody finds you and nothing goes out."
                else if (status.isNetworkMissing) "This phone isn't on a Wi-Fi network it can use." else listOfNotNull(
                    status.near.size.takeIf { it > 0 }?.let { if (it == 1) "One person is nearby" else "$it people are nearby" }, "Your other device is nearby".takeIf { status.ownIsNear },
                ).joinToString(". ").ifEmpty { "Nobody is nearby right now." }
        }
        if (now != null) Text(now, Modifier.padding(horizontal = 16.dp, vertical = 6.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun send(activity: MainActivity, share: YapperShare) {
    val text = "Add me on alo: ${share.webLink}"
    activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null))
}

@Composable
private fun ContactRow(contact: YapperContact, person: YapPerson?, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(onClick, Modifier.fillMaxWidth(), shape = carved(18.dp), color = colors.surfaceContainerLow, contentColor = colors.onSurface) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(42.dp).background(cardColour(contact.card.color), CircleShape), contentAlignment = Alignment.Center) { Text(contact.card.monogram, style = MaterialTheme.typography.titleSmall, color = inkOn(cardColour(contact.card.color)), maxLines = 1) }
            Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                Text(contact.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(contact.trust.label + if (person != null && person.name != contact.name) ", ${person.name} in People" else if (person == null) ", not with anybody in People" else "", style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            KeyPicture(contact.card.badge, 32.dp)
        }
    }
}

/** Something that's so, and what you can do about it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Fact(icon: ImageVector, title: String, about: String, action: String? = null, busy: Boolean = false, second: Pair<String, () -> Unit>? = null, onAction: () -> Unit = {}) {
    val colors = MaterialTheme.colorScheme
    Surface(Modifier.fillMaxWidth(), carved(22.dp), colors.surfaceContainerLow, colors.onSurface) {
        Row(Modifier.padding(16.dp)) {
            Box(Modifier.size(40.dp).background(colors.primaryContainer, carved(14.dp)), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(20.dp), tint = colors.primary) }
            Column(Modifier.weight(1f).padding(start = 14.dp)) {
                Text(title, style = MaterialTheme.typography.titleMediumEmphasized)
                Text(about, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                if (action != null) Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    FilledTonalButton(onAction, enabled = !busy, shapes = ButtonDefaults.shapes()) { Text(action) }
                    if (second != null) TextButton(second.second, enabled = !busy) { Text(second.first) }
                    if (busy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.5.dp)
                }
            }
        }
    }
}

// ---------- your Mac ----------

@Composable
private fun OnYourMac(activity: MainActivity, mac: Looked, onAgain: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val scope = rememberCoroutineScope()
    var work by remember { mutableStateOf<Job?>(null) }
    var digits by remember { mutableStateOf<String?>(null) }
    var received by remember { mutableStateOf<YapperMac.Received?>(null) }
    fun run(what: suspend () -> Unit) {
        app.haptics.lightClick()
        work = scope.launch { try { what() } catch (e: CancellationException) { throw e } finally { digits = null; work = null }; onAgain() }
    }
    val busy = work != null
    digits?.let { code ->
        AlertDialog(
            onDismissRequest = {}, title = { Text("Now say yes on your Mac") },
            text = {
                Column {
                    Text("alo is asking there. Only say yes if it shows the same number:")
                    Text(code, Modifier.fillMaxWidth().padding(vertical = 18.dp), style = MaterialTheme.typography.displayMedium, textAlign = TextAlign.Center, letterSpacing = 6.sp)
                }
            },
            confirmButton = { TextButton(onClick = { work?.cancel() }) { Text("Cancel") } }
        )
    }
    received?.let { got ->
        AlertDialog(
            onDismissRequest = { received = null }, title = { Text("Be ${got.card.name} here too?") },
            text = { Text("The ID this phone has now ends. People who have its card are told where you went the next time they get your new one.") },
            confirmButton = { TextButton(onClick = { received = null; run { if (desk.attempt { desk.mac.accept(got) } != null) { app.haptics.play(YapHaptic.SPARKLE); desk.attempt { desk.mac.give() } } } }) { Text("Yes") } },
            dismissButton = { TextButton(onClick = { received = null }) { Text("No") } }
        )
    }
    val icon = Icons.Rounded.Laptop
    when (mac) {
        Looked.NoMac -> Fact(icon, "Your Mac", "Paired, your Mac can have the same ID, and each is a way back to the other.", "Pair a Mac") { activity.showSettings("MacSync") }
        Looked.Asking -> Fact(icon, "Your Mac", "Looking on your Mac", busy = true)
        is Looked.Not -> Fact(icon, "Your Mac", mac.trouble.message.orEmpty(), if (mac.trouble.kind == MacTrouble.Kind.PAIR_AGAIN) "Pair" else "Look again") { if (mac.trouble.kind == MacTrouble.Kind.PAIR_AGAIN) activity.showSettings("MacSync") else { app.haptics.lightClick(); onAgain() } }
        is Looked.Found -> when (val who = mac.who) {
            MacIs.Same -> Fact(icon, "The same on your Mac", "Cards you add on one show up on the other.")
            MacIs.NotYet, MacIs.Nobody, is MacIs.Somebody -> Fact(icon, "Not on your Mac yet", "Use it there too, and either is a way back to the other.", "Use it there", busy) { run { if (desk.attempt { desk.mac.give() } != null) app.haptics.play(YapHaptic.LANDED) } }
            is MacIs.Another -> Fact(
                icon, "Your Mac is somebody else", "It has another alo ID, ${who.card.name}. To people those are two of you. Choose one for both.", "Use the Mac's", busy,
                second = "Use this one" to { run { desk.attempt { desk.mac.send { code -> scope.launch { digits = code } } } } }
            ) { run { received = desk.attempt { desk.mac.fetch { code -> scope.launch { digits = code } } } } }
        }
    }
}

// ---------- changing it ----------

@Composable
private fun EditDialog(activity: MainActivity, card: YapperCard, onDone: () -> Unit) {
    val desk = activity.yap.yapper
    val scope = rememberCoroutineScope()
    var name by rememberSaveable { mutableStateOf(card.name) }
    var line by rememberSaveable { mutableStateOf(card.line) }
    var color by rememberSaveable { mutableIntStateOf(card.color) }
    AlertDialog(
        onDismissRequest = onDone, title = { Text("Your card") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                CardFields(name, line, { name = it }, { line = it })
                Colours(color) { activity.yap.haptics.keyTick(); color = it }
                Text("People who have your card keep the old one until you show them this one.", style = MaterialTheme.typography.bodySmall)
            }
        },
        confirmButton = { Button(onClick = { scope.launch { if (desk.attempt { desk.vault.edit(name, line, color) } != null) { activity.yap.haptics.play(YapHaptic.LANDED); onDone() } } }, enabled = YapperName.name(name).isNotEmpty()) { Text("Save") } },
        dismissButton = { TextButton(onClick = onDone) { Text("Cancel") } }
    )
}

// ---------- the way back ----------

/** A passphrase, and then the kit. Neither is any good without the other. */
@Composable
private fun KitDialog(activity: MainActivity, onDone: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val scope = rememberCoroutineScope()
    var passphrase by remember { mutableStateOf(YapperRecovery.suggestion()) }
    var own by remember { mutableStateOf(false) }
    var kit by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val keep = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { at ->
        val text = kit
        if (at != null && text != null) scope.launch {
            val kept = withContext(Dispatchers.IO) { runCatching { activity.contentResolver.openOutputStream(at)!!.use { it.write("alo ID recovery kit. It opens with the passphrase you wrote down.\n\n$text\n".toByteArray()) } }.isSuccess }
            app.emit(if (kept) "Kit saved. Keep the passphrase somewhere else" else "The kit couldn't be saved there")
            if (kept) onDone()
        }
    }
    AlertDialog(
        onDismissRequest = onDone, title = { Text(if (kit == null) "Write this down" else "Now save the kit") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (kit != null) Text("Put it anywhere you'd find it again, like a drive or an email to yourself. Without the passphrase it's no use to anybody, you included.")
                else {
                    Text("The kit only opens with this passphrase. Nobody can tell you what it was.")
                    // In one line whatever the screen: a group broken in two is easily copied down wrong.
                    if (own) OutlinedTextField(passphrase, { passphrase = it }, Modifier.fillMaxWidth(), label = { Text("${YapperRecovery.SHORTEST} characters or more") }, singleLine = true, shape = carved(20.dp), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                    else SelectionContainer { Text(passphrase, Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHighest, carved(16.dp)).padding(horizontal = 12.dp, vertical = 16.dp), autoSize = TextAutoSize.StepBased(10.sp, 22.sp, 0.5.sp), maxLines = 1, style = MaterialTheme.typography.titleLarge, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center) }
                    Row {
                        TextButton(onClick = { own = false; passphrase = YapperRecovery.suggestion() }) { Text("Another one") }
                        if (!own) TextButton(onClick = { own = true; passphrase = "" }) { Text("Type my own") }
                    }
                }
            }
        },
        confirmButton = {
            val made = kit
            if (made != null) Button(onClick = { keep.launch("alo recovery kit.txt") }) { Text("Save it") }
            else Button(enabled = !busy && YapperRecovery.isStrong(passphrase), onClick = {
                busy = true
                scope.launch { kit = desk.attempt { YapperRecovery.text(desk.vault.kit(passphrase)) }; busy = false }
            }) { Text(if (busy) "Making it" else "I've written it down") }
        },
        dismissButton = { TextButton(onClick = onDone) { Text("Cancel") } }
    )
}

@Composable
private fun RestoreDialog(activity: MainActivity, onDone: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val scope = rememberCoroutineScope()
    var text by remember { mutableStateOf("") }
    var passphrase by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val kit = remember(text) { YapperRecovery.kit(text) }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { at ->
        if (at != null) scope.launch { text = withContext(Dispatchers.IO) { runCatching { activity.contentResolver.openInputStream(at)!!.use { String(it.readNBytes(16_384)) } }.getOrDefault("") }; if (YapperRecovery.kit(text) == null) app.emit("There's no recovery kit in that file") }
    }
    AlertDialog(
        onDismissRequest = onDone, title = { Text("Your recovery kit") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (kit == null) {
                    Text("Open the file you saved, or paste what's in it. One from an iPhone or a Mac works too.")
                    FilledTonalButton(onClick = { open.launch(arrayOf("text/*", "application/octet-stream")) }) { Text("Open a file") }
                    OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), label = { Text("Or paste it") }, maxLines = 3, shape = carved(20.dp), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                } else {
                    Text("That's a kit. Now the passphrase you wrote down with it.")
                    OutlinedTextField(passphrase, { passphrase = it }, Modifier.fillMaxWidth(), label = { Text("Passphrase") }, singleLine = true, shape = carved(20.dp), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                }
            }
        },
        confirmButton = {
            Button(enabled = kit != null && passphrase.isNotBlank() && !busy, onClick = {
                busy = true
                scope.launch {
                    if (desk.attempt { desk.vault.restore(kit!!, passphrase) } != null) { app.haptics.play(YapHaptic.SPARKLE); onDone() } else app.haptics.play(YapHaptic.WOBBLE)
                    busy = false
                }
            }) { Text(if (busy) "Opening it" else "Bring me back") }
        },
        dismissButton = { TextButton(onClick = onDone) { Text("Cancel") } }
    )
}

// ---------- somebody else's ----------

/** A card from a link, of somebody new. */
@Composable
internal fun CardQuestion(activity: MainActivity, share: YapperShare, namesake: Boolean) {
    val card = share.card
    AlertDialog(
        onDismissRequest = {}, title = { Text("Add ${card.name}?") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                CardFace(card.name, card.line, card.color, card.badge, null)
                Text(if (namesake) "You have a card from somebody with this name, and this is another key. Ask them before you add it." else "A link is only as sure as the chat it came through. Scan theirs when you meet.")
            }
        },
        confirmButton = { Button(onClick = { activity.yap.haptics.play(YapHaptic.SPARKLE); activity.yap.yapper.answer(true) }) { Text("Add") } },
        dismissButton = { TextButton(onClick = { activity.yap.yapper.answer(false) }) { Text("Not now") } }
    )
}

/** Somebody's card, how sure it is that it's theirs, and how to make sure. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun ContactDialog(activity: MainActivity, contact: YapperContact, onDismiss: () -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val scope = rememberCoroutineScope()
    val people by app.people.people.collectAsState()
    val person = people.firstOrNull { p -> p.ids.any { it.app == YAPPER_ID && it.key in contact.allIds } }
    val number = remember(contact) { desk.vault.safetyCode(contact) }
    var placing by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf(false) }
    if (placing) return WhoseDialog(activity, contact.link, people, onDismiss = { placing = false }) { who ->
        placing = false
        app.haptics.play(YapHaptic.CLUNK)
        app.people.link((who ?: app.people.add(contact.name, themeForSomeoneNew(people, app.repository.settings.value.look.mode))).id, contact.link)
        onDismiss()
    }
    if (removing) return AlertDialog(
        onDismissRequest = { removing = false }, title = { Text("Remove this card?") }, text = { Text("${contact.name} has to show you theirs again. They aren't told, and what you have of them in People stays.") },
        confirmButton = { TextButton(onClick = { scope.launch { desk.attempt { desk.vault.remove(contact.id) }; app.haptics.play(YapHaptic.UNDO); onDismiss() } }) { Text("Remove", color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton(onClick = { removing = false }) { Text("Cancel") } }
    )
    fun said(same: Boolean) { scope.launch { desk.attempt { desk.vault.verified(same, contact.id) }; app.haptics.play(if (same) YapHaptic.CLUNK else YapHaptic.WOBBLE) } }
    AlertDialog(
        onDismissRequest = onDismiss,
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                CardFace(contact.name, contact.card.line, contact.card.color, contact.card.badge, null)
                Text(contact.trust.label, style = MaterialTheme.typography.titleMediumEmphasized, color = MaterialTheme.colorScheme.onSurface)
                if (number != null) {
                    Text(if (contact.trust == YapperTrust.VERIFIED) "You compared this number, and it was the same on both:" else "To be sure nobody is in between, read this out to each other. It has to be the same on both:")
                    Text(number.split(' ').chunked(2).joinToString("\n") { it.joinToString("  ") }, Modifier.fillMaxWidth(), style = MaterialTheme.typography.headlineSmall, fontFamily = FontFamily.Monospace, textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurface)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                        if (contact.trust != YapperTrust.VERIFIED) FilledTonalButton(onClick = { said(true) }, shapes = ButtonDefaults.shapes()) { Text("It's the same") }
                        TextButton(onClick = { said(false) }) { Text(if (contact.trust == YapperTrust.VERIFIED) "It isn't any more" else "It isn't") }
                    }
                }
                Row {
                    TextButton(onClick = { placing = true }) { Text(if (person == null) "Who is it?" else "Not ${person.name}?") }
                    Spacer(Modifier.width(4.dp))
                    TextButton(onClick = { removing = true }) { Text("Remove") }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Done") } }
    )
}

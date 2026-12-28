package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

class VoicesTest {
    @get:Rule val folder = TemporaryFolder()
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private fun voices() = MacVoices(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined)
    private val now = 1_800_000_000_000L
    private fun record(id: String, name: String, isYou: Boolean? = null, gone: Boolean = false) = MacVoiceRecord(id, name, gone, isYou)
    private fun onMac(id: String, name: String) = ChatLink(VOICE_ON_MAC, id, name)
    private fun person(id: String, name: String, vararg voices: ChatLink) = YapPerson(id = id, name = name, voices = voices.toList())
    private var n = 0
    private fun line(speaker: String, text: String = "words", at: Long = now, mac: Boolean = true, person: String? = null) =
        YapTranscriptTurn(id = "line-${n++}", speaker = speaker, text = text, timestampMillis = at, mac = mac, person = person)

    // ---------- what the Mac says ----------

    @Test fun onlyNamesAreKeptAndNobodyCanReadThem() {
        voices().learned(listOf(record("1", "Ana"), record("2", "Me Myself", isYou = true), record("3", "", gone = true), record("4", "  ")), now)
        val again = voices()
        assertEquals(listOf("Ana" to false, "Me Myself" to true), again.all.value.map { it.name to it.isYou })
        assertEquals(now, again.askedAtMillis)
        assertFalse("Ana" in File(folder.root, "voices.sealed").readBytes().toString(Charsets.ISO_8859_1))
    }

    @Test fun aNewNameOnTheMacIsStillTheSameVoice() {
        val voices = voices()
        voices.learned(listOf(record("1", "Ana")), now)
        voices.learned(listOf(record("1", "Ana Banerjee")), now)
        val who = WhoSaid(listOf(person("a", "Ana B", onMac("1", "Ana"))), voices.all.value)
        assertEquals("a", who.person(line("Ana"))?.id)
        assertEquals("a", who.person(line("ana banerjee "))?.id)
    }

    @Test fun whoeverTheMacForgetsKeepsTheirWords() {
        val voices = voices()
        voices.learned(listOf(record("1", "Ana")), now)
        voices.learned(emptyList(), now)
        assertTrue(voices.all.value.single().isGone)
        assertEquals("a", WhoSaid(listOf(person("a", "Ana", onMac("1", "Ana"))), voices.all.value).person(line("Ana"))?.id)
        assertEquals("nobody to link any more", emptyList<HeardVoice>(), KnownVoices.of(listOf(line("Ana")), voices.all.value, emptyList()))
    }

    @Test fun withoutTheMacOnlyThoseYouLinkedKeepTheirName() {
        val voices = voices()
        voices.learned(listOf(record("1", "Ana"), record("2", "Ben")), now)
        voices.forget(setOf("1"))
        assertEquals(listOf("Ana"), voices.all.value.map { it.name })
        voices.forget()
        assertFalse(File(folder.root, "voices.sealed").exists())
    }

    @Test fun theMacIsAskedNowAndThenOrWhenSomebodyNewSpeaks() {
        val voices = voices()
        assertTrue("never asked", voices.isDue(emptyList(), now))
        voices.learned(listOf(record("1", "Ana")), now)
        val hour = 3_600_000L
        assertFalse(voices.isDue(listOf(line("Ana"), line("Speaker 2 · Mac"), line("You")), now + hour))
        assertTrue(voices.isDue(listOf(line("Ben")), now + hour))
        assertFalse("not over and over", voices.isDue(listOf(line("Ben")), now + 60_000))
        assertFalse("this phone's own", voices.isDue(listOf(line("Ben", mac = false)), now + hour))
        assertTrue(voices.isDue(emptyList(), now + 7 * hour))
        assertTrue("the clock was set back", voices.isDue(emptyList(), now - hour))
    }

    // ---------- who said it ----------

    @Test fun aLinkedVoiceHasThePersonsNameAndYouAreYou() {
        val who = WhoSaid(listOf(person("a", "Ana Banerjee", onMac("1", "Ana"))), listOf(MacVoice("1", "Ana"), MacVoice("2", "Sam", isYou = true), MacVoice("3", "Ben")))
        assertEquals("Ana Banerjee" to "a", who.named(line("Ana")).let { it.speaker to it.person })
        assertEquals("You" to null, who.named(line("Sam")).let { it.speaker to it.person })
        assertEquals("Ben" to null, who.named(line("Ben")).let { it.speaker to it.person })
        assertEquals("Speaker 2 · Mac", who.named(line("Speaker 2 · Mac")).speaker)
    }

    /** The lines say "Ana" for both, and what one said mustn't be put to the other. */
    @Test fun twoVoicesWithOneNameAreNobodys() {
        val both = listOf(MacVoice("1", "Ana"), MacVoice("2", "ana"))
        val ana = person("a", "Ana", onMac("1", "Ana"))
        assertNull(WhoSaid(listOf(ana), both).person(line("Ana")))
        assertEquals("unless both are the same person's", "a", WhoSaid(listOf(person("a", "Ana", onMac("1", "Ana"), onMac("2", "ana"))), both).person(line("Ana"))?.id)
        assertEquals(emptyList<HeardVoice>(), KnownVoices.of(listOf(line("Ana")), both, emptyList()))
    }

    @Test fun whoHasTheNameNowComesBeforeWhoHadIt() {
        val who = WhoSaid(listOf(person("a", "Ana", onMac("1", "Anna")), person("b", "Bea", onMac("2", "Ana"))), listOf(MacVoice("1", "Anna", before = setOf("Ana")), MacVoice("2", "Ana")))
        assertEquals("b", who.person(line("Ana"))?.id)
        assertEquals("a", who.person(line("Anna"))?.id)
    }

    @Test fun theMacsAnaIsntThisPhonesAna() {
        val who = WhoSaid(listOf(person("a", "Ana", onMac("1", "Ana"))), listOf(MacVoice("1", "Ana")))
        assertNull(who.person(line("Ana", mac = false)))
        val here = WhoSaid(listOf(person("a", "Ana", ChatLink(VOICE_ON_PHONE, "p1", "Ana"))))
        assertEquals("a", here.person(line("Ana", mac = false))?.id)
        assertNull(here.person(line("Ana")))
    }

    @Test fun aLineYouGaveSomebodyIsTheirsForAsLongAsTheyreHere() {
        val given = line("Speaker 2 · Mac", person = "a")
        assertEquals("Ana", WhoSaid(listOf(person("a", "Ana"))).named(given).speaker)
        val left = WhoSaid(listOf(person("b", "Ben"))).named(given)
        assertEquals("Speaker 2 · Mac" to null, left.speaker to left.person)
        assertNull(WhoSaid().named(given).person)
    }

    @Test fun aMacThatCantBeAskedIsNoReasonToForgetWhoItWas() {
        assertEquals("a", WhoSaid(listOf(person("a", "Ana", onMac("1", "Ana"))), emptyList()).person(line("Ana"))?.id)
    }

    // ---------- who there is to link ----------

    @Test fun voicesComeWithHowOftenTheySpokeAndWhatTheySaidLast() {
        val found = KnownVoices.of(
            listOf(line("Ana", "first", now), line("ANA", "last", now + 2), line("Ana", "somebody else's", now + 9, person = "x"), line("Sam", "me", now + 5), line("Cy", "here", now + 1, mac = false)),
            listOf(MacVoice("1", "Ana"), MacVoice("2", "Sam", isYou = true), MacVoice("3", "Ben")), listOf("p1" to "Cy", "p2" to "You")
        )
        assertEquals(listOf(onMac("1", "Ana") to 2, ChatLink(VOICE_ON_PHONE, "p1", "Cy") to 1, onMac("3", "Ben") to 0), found.map { it.link to it.times })
        assertEquals("last", found.first().last)
    }

    @Test fun aVoiceIsOfferedToWhoeverItFitsButNeverWhenItCouldBeTwo() {
        fun seen(vararg links: ChatLink) = links.map { SeenChat(it, now) }
        val ana = person("a", "Ana Banerjee")
        val found = ChatMatch.find(listOf(ana, person("b", "Ben")), seen(onMac("1", "Ana"), ChatLink(VOICE_ON_PHONE, "p", "Ana"), onMac("3", "Dev")), emptySet()).single()
        assertEquals("a" to listOf(VOICE_ON_MAC, VOICE_ON_PHONE), found.person!!.id to found.chats.map { it.app })
        assertEquals("two people it could be", emptyList<Match>(), ChatMatch.find(listOf(ana, person("c", "Ana Costa")), seen(onMac("1", "Ana")), emptySet()))
        assertEquals("two voices it could be", emptyList<Match>(), ChatMatch.find(listOf(ana), seen(onMac("1", "Ana"), onMac("2", "Ana B")), emptySet()))
        assertEquals("but one of them has the very name", listOf("2"), ChatMatch.find(listOf(ana), seen(onMac("1", "Ana"), onMac("2", "Ana Banerjee")), emptySet()).single().chats.map { it.key })
        assertEquals("said already that it isn't", emptyList<Match>(), ChatMatch.find(listOf(ana), seen(onMac("1", "Ana")), setOf(ChatMatch.pair("a", onMac("1", "Ana").id))))
    }

    @Test fun aVoiceAndAChatCanMakeSomebodyNew() {
        val found = ChatMatch.find(emptyList(), listOf(SeenChat(onMac("1", "Ana"), now), SeenChat(ChatLink("green", "c", "Ana Banerjee"), now)), emptySet()).single()
        assertNull(found.person)
        assertEquals("Ana Banerjee", found.name)
    }

    /** Its id is a long number now and then, and no telephone has it. */
    @Test fun anIdIsNoPhoneNumber() {
        assertNull(ChatMatch.like(ChatLink(VOICE_ON_MAC, "15550100199", "Ana"), ChatLink("sms", "15550100199", "Ben")))
    }

    // ---------- what they said ----------

    private fun talks(vararg lines: YapTranscriptTurn) = AmbientTalk.talks(lines.toList())

    @Test fun whatSomebodySaidIsFoundTalkByTalk() {
        val hour = 3_600_000L
        val talks = talks(line("Ana", "one", now - 2 * hour, person = "a"), line("Ben", "two", now - 2 * hour + 1), line("Ben", "three", now - hour), line("Ana", "four", now, person = "a"))
        assertEquals(listOf(listOf("four"), listOf("one")), Aloud.of("a", talks).map { out -> out.said.map { it.turn.text } })
        assertEquals(emptyList<OutLoud>(), Aloud.of("b", talks))
    }

    @Test fun onlyWhatWasBetweenTheTwoOfYouCountsAsAsked() {
        val alone = talks(line("Ana", "Can you send me the address?", now - 1_000, person = "a"), line("You", "I'll send you the address tonight", now))
        assertEquals(listOf(false, true), Aloud.between("a", alone, now).map { it.mine })
        val crowd = talks(line("Ana", "Can you send me the address?", now - 1_000, person = "a"), line("You", "sure", now), line("Ben", "me too", now + 1))
        assertEquals(emptyList<YapMessage>(), Aloud.between("a", crowd, now))
        assertEquals("nor what's long ago", emptyList<YapMessage>(), Aloud.between("a", alone, now + 8 * 24 * 3_600_000L))
    }
}

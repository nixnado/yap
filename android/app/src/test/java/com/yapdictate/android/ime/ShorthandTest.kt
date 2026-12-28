package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.concurrent.thread

class ShorthandTest {

    private companion object {
        val dict = File("src/main/assets/dict")
        val lexicon = GlideLexicon.parse(File(dict, "en_glide.txt").readText())
        val pairs = GlidePairs(File(dict, "en_pairs.txt").readText())
        val shorthand = Shorthand(lexicon, pairs)

        /** What was typed, and what was meant. A few of the short forms were added because of what went wrong here. */
        val SHORT = sentences("""
            r u cmng to th prty tn|Are you coming to the party tonight
            cn we mv th mtg to 3pm|Can we move the meeting to 3pm
            im rnng lt, b thr in 10|I'm running late, be there in 10
            pls cll me whn u gt hm|Please call me when you get home
            did u gt th tckts fr sat|did you get the tickets for sat
            whts th addrss|What's the address
            thx fr yr hlp ystrdy|Thanks for your help yesterday
            cn u pck up sm mlk on th wy hm|Can you pick up some milk on the way home
            i wll snd it tmrw mrng|I will send it tomorrow morning
            wht tm is dnnr|What time is dinner
            hw ws ur wknd|How was your weekend
            lts grb lnch at nn|Let's grab lunch at noon
            cnt tlk rn, txt me|Can't talk right now, text me
            dd u fnsh th rprt fr mndy|Did you finish the report for Monday
            i thnk we shld wt|I think we should wait
            plz dnt tll ana abt th srprs|Please don't tell ana about the surprise
            wr shld we mt|Where should we meet
            th trn is dlyd agn|The train is delayed again
            hv u sn my kys|Have you seen my keys
            gt it, thx|Got it, thanks
            no prblm, tk ur tm|no problem, take your time
            sry i mssd ur cll|Sorry I missed your call
            cn i brrw ur chrgr|Can I borrow your charger
            we r out of brd nd eggs|we are out of bread and eggs
            hppy bday!|Happy birthday!
            lv the offc at 6|Leave the office at 6
            whn ds th shw strt|When does the show start
            snd me th lnk plz|Send me the link please
            wrkng frm hm tdy|Working from home today
            cn smn opn th door|Can someone open the door
            i frgt my wllt|I forgot my wallet
            ths is rlly gd nws|This is really good news
            hw mch ds it cst|How much does it cost
            th mv ws grt, u shld wtch it|The movie was great, you should watch it
            cn we tlk abt ths ltr|Can we talk about this later
            i nd a brk|I need a break
            r thy stll thr|Are they still there
            bring ur lptp tmrw|bring your laptop tomorrow
            jst lft, c u sn|Just left, see you soon
            dnnr ws dlcs|Dinner was delicious
            cn u chck if th wndw is clsd|Can you check if the window is closed
            gd mrng, hw r u|Good morning, how are you
            wll u b at wrk on frdy|Will you be at work on Friday
            i dnt hv tm tdy|I don't have time today
            th kds r aslp|The kids are asleep
            lk at ths phto|Look at this photo
            hs anyn sn th rmt|Has anyone seen the remote
            fl bttr sn|Feel better soon
            we nd to bk th htl bfr fri|we need to book the hotel before fri
            gv me 5 mins|Give me 5 mins
            tht snds lk a pln|That sounds like a plan
            wht r u dng ths wknd|What are you doing this weekend
            my phn is dyng|my phone is dying
            cll yr mthr|Call your mother
            ddnt gt ur msg til nw|Didn't get your message til now
            thnk u so mch|Thank you so much
            hp u fl bttr|Hope you feel better
            wnt to gt cff|Want to get coffee
            th wthr is trrbl tdy|The weather is terrible today
            i wnt b thr tnt|I won't be there tonight
            yr flght lnds at 8|Your flight lands at 8
            hv a gd trp|Have a good trip
            cn u prnt ths fr me|Can you print this for me
            lst nght ws fn|Last night was fun
        """)

        /**
         * Written when the engine was done, so how it does here is how it does. Only "plc" was allowed
         * to be "place" because of them, which put one more word right and no more sentences.
         */
        val UNSEEN = sentences("""
            cn u gt th dr|Can you get the door
            wht tm ds yr trn lv|What time does your train leave
            i hv to wrk lt tnt|I have to work late tonight
            dd u tk th dg out|Did you take the dog out
            pls snd me th invc|Please send me the invoice
            thx fr cmng ystrdy|Thanks for coming yesterday
            whr r my glsss|Where are my glasses
            th pzz is hr|The pizza is here
            cn we go to th prk ltr|Can we go to the park later
            i thnk i lft my bg at yr plc|I think I left my bag at your place
            hw is ur mthr dng|How is your mother doing
            sry i cnt mk it tdy|Sorry I can't make it today
            lts wtch smthng fnny|Let's watch something funny
            wll u hlp me wth ths|Will you help me with this
            gd nght, slp wll|Good night, sleep well
            th cffe hr is grt|The coffee here is great
            whn is th nxt mtng|When is the next meeting
            i am lvng nw|I am leaving now
            dnt wt fr me|Don't wait for me
            cn u rd ths bfr u snd it|Can you read this before you send it
            wht dd th tchr sy|What did the teacher say
            my cr wnt strt|my car won't start
            bring sm wtr nd sncks|bring some water and snacks
            r u cmng wth us|Are you coming with us
            hv u pd th bll|Have you paid the bill
            th rd is clsd|The road is closed
            i nd nw shs|I need new shoes
            tll me whn u r rdy|Tell me when you are ready
            we wnt to th bch ystrdy|we went to the beach yesterday
            hs th mlmn bn yt|Has the mailman been yet
            cngrts on th nw jb|Congrats on the new job
            cll th plmbr plz|Call the plumber please
            is ths st tkn|is this seat taken
            i cnt fnd my pssprt|I can't find my passport
            u wr rght abt hm|You were right about him
            th grls r at schl|The girls are at school
            shld i brng dssrt|Should I bring dessert
            wht a btfl dy|What a beautiful day
            snd th fls to mia pls|Send the files to mia please
            hw fr is th htl|How far is the hotel
        """)

        fun sentences(lines: String) = lines.trimIndent().lines().map { line -> line.split('|').let { it[0] to it[1] } }

        val ORDINARY = """
            See you tomorrow
            i am here
            she is ill
            Ben was ill last week so he stayed home
            lol ok
            btw idk if Mia is coming
            Meet me at 5 pm by the front gate
            it took 3 hr to get there
            we went with plan b in the end
            The parcel weighs 2 kg and costs 14 dollars
            https://example.com/th/cn is the link
            Send it to ana@example.com please
            Ana said the wifi is down again
            can you bring my grey hoodie
            Is the airbnb near the beach?
            my mum's birthday is on the 3rd
            the dog's lead is by the door
            I made quinoa salad for lunch
            He's in the UK until Friday
            Let me know when you land
            I'll be there in ten minutes
            don't forget your keys
            are we still on for tonight?
            That sounds great, thank you!
            Running late, sorry
            Did you watch the game last night
            no worries, take your time
            what a day
            We should try that new ramen place
            happy birthday Mia! hope it's a good one
            I think the meeting got moved to Tuesday
            the train leaves at 7:45 from platform 2
            ok sounds good
            Could you turn the ac down a bit
            she cc'd me on the email
            my gym closes at 10
            hmm not sure about that
            is it ok if I bring a friend
            The kids are asleep, finally
            I paid with my card, not cash
            You were right about the traffic
            its raining here
            well that was fun
            they were out of oat milk
            omg yes
            Can we do Thursday instead?
            call me when you get home
            I left the charger at your place
            how much was the taxi
            Nothing much, just watching tv
            the usb cable is in the top drawer
            i need cash, where is the nearest atm
            drink some water and go to sleep
            Ben and Ana are getting married in June
            it's 20 usd per person
            we're almost there, 5 min
            did you get my dm
            Great job on the presentation
            please don't tell anyone yet
            What's the dress code?
            Can you call the dentist for me?
            I'm on the train, back by six
            the cat knocked over my coffee
            Ana wants to know if you eat fish
            we need milk, eggs and rice
            My laptop battery is dying
            Is the pool open on Sundays?
            sorry, wrong chat
            got it, thanks
            The rent is due on the 1st
            I'm in LA until Thursday
            Ben's flight got moved to 6:20
            do you have a spare phone charger
            Try turning the router off and on
            the pdf won't open on my phone
            who's picking up the cake?
            i'll text you the address
            Looks good to me
            Not sure yet, ask me tomorrow
            That was so funny haha
            she got into med school!
            the exam is in room b
            Could you proofread my cv
            I can't hear you, the mic is off
            our wedding is on 12/09
            the new sofa is 220 cm wide
            he runs 5 km every morning
            What's your eta?
            I need a new sim card
            the tv remote is under the couch
            can we push it to 4:30
            ugh, mondays
            how do I export this as a csv
            we lost the wifi password again
            my mum says hi
            Mia is allergic to nuts
            i think it's a bug in the app
            Pick any seat you like
            the gp said to rest for a week
            Do we have any AAA batteries?
            send me the pics when you can
            nah, I'm good
            the ps5 is on sale
            Let's do sushi tonight
            my shift ends at 11
            the bill came to 84 euros
            could be worse lol
            Leave it by the door, thanks
            where's the nearest bus stop
            I bought a used bmw
            the hdmi cable is missing
            He said he'd call back
            it's on the 2nd floor
            just landed, waiting for my bag
            is that the final version?
            Good morning! Slept well?
            the meeting is at 10 am sharp
            no idea tbh
            turn left at the lights
            I'll have the pad thai
        """.trimIndent().lines()
    }

    private fun written(text: String) = shorthand.expand(text)?.text

    @Test
    fun sentencesAreWrittenOut() {
        for ((typed, meant) in listOf(
            "cn u snd th rprt" to "Can you send the report",
            "tm" to "tomorrow",
            "Cn u hlp?" to "Can you help?",
            "can u b thr at 5?" to "can you be there at 5?",
            "jst gt bck frm wrk" to "Just got back from work",
            "dnt frgt th mtg" to "Don't forget the meeting",
            "i dont know" to "I don't know",
            "ill nt b thr" to "I'll not be there",
            "he ws ill tdy" to "he was ill today",
            "(cn u cm)" to "(Can you come)",
            "cn u  snd it " to "Can you  send it ",
            "Hi.\ncn u cm" to "Hi.\nCan you come",
            "wht tm shld i cm" to "What time should I come",
        )) assertEquals(meant, written(typed))
    }

    /** How many sentences are right to the letter, and how many of their words. */
    private fun share(name: String, sentences: List<Pair<String, String>>): Pair<Double, Double> {
        var words = 0
        var wordsRight = 0
        val wrong = sentences.filter { (typed, meant) ->
            val got = written(typed) ?: typed
            val wanted = meant.split(' ')
            words += wanted.size
            wordsRight += got.split(' ').zip(wanted).count { (a, b) -> a == b }
            got != meant
        }
        val right = sentences.size - wrong.size
        println("shorthand, $name: $right of ${sentences.size} sentences fully right, $wordsRight of $words words")
        for ((typed, meant) in wrong) println("  $typed -> ${written(typed)}, not $meant")
        return right.toDouble() / sentences.size to wordsRight.toDouble() / words
    }

    @Test
    fun mostShortSentencesComeOutRight() {
        val (sentences, words) = share("known", SHORT)
        assertTrue("$sentences of the sentences, $words of the words", sentences > 0.85 && words > 0.95)
        val (unseen, unseenWords) = share("unseen", UNSEEN)
        assertTrue("$unseen of the sentences, $unseenWords of the words", unseen > 0.6 && unseenWords > 0.9)
    }

    @Test
    fun ordinarySentencesAreLeftAlone() {
        val changed = ORDINARY.mapNotNull { line -> written(line)?.let { "$line -> $it" } }
        println("ordinary: ${ORDINARY.size - changed.size} of ${ORDINARY.size} left alone")
        assertEquals(emptyList<String>(), changed)
    }

    @Test
    fun whatMayBeMeantStays() {
        for (text in listOf(
            "", " ", "THX", "NYC", "ask Jn", "meet at 5 pm", "it took 3 hr", "plan b", "kubernetes", "https://a.co/cn", "me@th.co", "@th",
            "#cn", "x2", "12 34", "🙂", "my gym", "нт", "lol ok", "ill again", "where is the nearest atm",
        )) assertNull(text, written(text))
        assertEquals("Talk to Ana about NYC thanks", written("tlk to Ana abt NYC thx"))
    }

    @Test
    fun guessesThatChangeTheMeaningAreMarked() {
        val read = shorthand.expand("i cnt mk it tm.")!!
        assertEquals("I can't make it tomorrow.", read.text)
        assertEquals(listOf("cnt", "tm"), read.doubts.map { it.typed })
        assertEquals(listOf("can't", "tomorrow"), read.doubts.map { read.text.substring(it.start, it.end) })
        // What the user wrote themselves is no guess.
        assertEquals(emptyList<Doubt>(), shorthand.expand("not tomorrow plz")!!.doubts)
    }

    @Test
    fun marksFitTheTextAndNeverOfferWhatIsThere() {
        for ((typed, _) in SHORT) {
            val read = shorthand.expand(typed) ?: continue
            var last = 0
            for (doubt in read.doubts) {
                assertTrue(doubt.start >= last && doubt.end > doubt.start && doubt.end <= read.text.length)
                assertFalse(read.text.substring(doubt.start, doubt.end) in doubt.others)
                last = doubt.end
            }
        }
    }

    @Test
    fun wordsTheUserWritesCountForMore() {
        assertEquals("we saw the bird", written("we saw th brd"))
        val bearded = Shorthand(lexicon, pairs) { if (it == "beard") 60 else 0 }
        assertEquals("we saw the beard", bearded.expand("we saw th brd")!!.text)
        // A name nobody else knows, typed in lowercase, is no short form.
        assertEquals("ask zorbix about it", Shorthand(lexicon, pairs) { if (it == "zorbix") 9 else 0 }.expand("ask zorbix abt it")!!.text)
    }

    @Test
    fun nobodyFindsACoarseWordTheyDidNotType() {
        val coarse = setOf("shit", "fuck", "dick", "bitch", "cock", "ass")
        for (typed in listOf("sht", "fck", "dck", "btch", "ths is sht")) {
            val read = shorthand.expand(typed) ?: continue
            val all = read.text.split(' ') + read.doubts.flatMap { it.others }
            assertTrue("$typed -> $all", all.none { it.lowercase() in coarse })
        }
    }

    @Test
    fun onlyTheEndOfAnEndlessTextIsRead() {
        val read = shorthand.expand("rprt ".repeat(400) + "tm")!!.text
        assertTrue(read.startsWith("rprt rprt ") && read.endsWith(" report tomorrow"))
        assertEquals(401, read.split(' ').size)
    }

    @Test
    fun itIsQuickAndMayBeAskedFromSeveralThreads() {
        val fresh = Shorthand(lexicon, pairs)
        val typed = "cn u snd th rprt to th offc bfr th mtg tmrw"
        val began = System.nanoTime()
        fresh.expand(typed)
        val first = (System.nanoTime() - began) / 1e6
        repeat(200) { fresh.expand(typed) }
        val times = List(101) { System.nanoTime().let { from -> fresh.expand(typed); (System.nanoTime() - from) / 1e6 } }.sorted()
        println("shorthand: first sentence with its index %.0f ms, then %.2f ms, slowest %.2f ms".format(first, times[50], times.last()))
        assertTrue("index took $first ms", first < 300)
        assertTrue("a sentence took ${times[50]} ms", times[50] < 30)

        val shared = Shorthand(lexicon, pairs)
        val seen = java.util.Collections.synchronizedSet(HashSet<String?>())
        List(8) { thread { seen += shared.expand(typed)?.text } }.forEach { it.join() }
        assertEquals(1, seen.size)
        assertNotNull(seen.single())
    }
}

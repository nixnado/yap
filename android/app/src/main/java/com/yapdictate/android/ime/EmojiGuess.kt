package com.yapdictate.android.ime

/**
 * Which emoji goes with what you've just typed. Only where hardly anybody would mean anything else:
 * "book" is as often a table as something to read, so it has none, and "great" only counts when it's
 * all you say.
 */
internal object EmojiGuess {

    /** For the last word or phrase before the cursor, likeliest first. Spaces after it don't matter; a full stop does, as that's a finished sentence. */
    fun after(text: String): List<String> {
        val before = text.takeLast(WINDOW)
        val words = ArrayList<String>()
        /** For each of [words], whether nothing was said before it. */
        val opens = ArrayList<Boolean>()
        var end = before.length
        while (words.size < LONGEST_PHRASE) {
            var to = end
            while (to > 0 && before[to - 1].isWhitespace() && before[to - 1] != '\n') to--
            var from = to
            while (from > 0 && (before[from - 1].isLetter() || before[from - 1] in "'’")) from--
            // "#fire", "x.love" and "3am": it's part of something else.
            if (from == to || from > 0 && !before[from - 1].isWhitespace() && before[from - 1] !in "([{“‘\"") break
            opens.add(0, before.take(from).trimEnd(' ', '\t').let { it.isEmpty() || it.last() in "\n.!?…," })
            words.add(0, before.substring(from, to).lowercase().replace('’', '\''))
            end = from
        }
        for (first in words.indices) {
            val phrase = words.drop(first).joinToString(" ")
            val found = always[phrase] ?: whenAlone[phrase].takeIf { opens[first] } ?: continue
            // "Not happy", "no coffee"
            return if (first > 0 && isNegation(words[first - 1])) emptyList() else found
        }
        return emptyList()
    }

    private fun isNegation(word: String) = word in setOf("not", "no", "never", "without", "dont", "cant", "isnt") || word.endsWith("n't")

    private const val LONGEST_PHRASE = 3
    /** Enough for three words. */
    private const val WINDOW = 80

    /** A line for each: `word, a phrase: 😂 🤣`. */
    private fun table(lines: String): Map<String, List<String>> = buildMap {
        for (line in lines.trim().lines()) {
            val (words, emoji) = line.split(':', limit = 2)
            val each = emoji.trim().split(' ')
            for (word in words.split(',')) put(word.trim(), each)
        }
    }

    /** They mean this as an answer, and much else in a sentence. */
    internal val whenAlone = table(
        """
        yes, yep, yeah, yup, ok, okay, sure, agreed: 👍 👌 ✅
        no, nope: 👎 🙅 ❌
        great, excellent: 👍 👏 🙌
        perfect: 👌 💯
        nice: 👌 👍
        cool: 😎 👍
        sweet: 😊 🙌
        love: ❤️ 😍 🥰
        done, finished: ✅ 🎉
        hello, hi, hey: 👋 😊
        see you, see ya: 👋 😘
        morning: ☀️ 🌅 ☕
        welcome: 😊 🤗
        sorry: 🙏 😔 😅
        please: 🙏 🥺
        maybe: 🤷 🤔
        whatever: 🙄 🤷
        peace: ✌️ ☮️
        funny: 😂 😆
        """
    )

    internal val always = table(
        """
        haha, hahaha, hahahaha, lol, lmao, rofl, hilarious, so funny, that's funny: 😂 🤣 😆
        jk, kidding, just kidding: 😜 😂
        so happy, i'm happy, i'm so happy, so glad: 😊 😄 🥰
        yay, woohoo, hooray, woo: 🎉 🥳 🙌
        i love you, love you, love u, ily, in love, my love, much love, lots of love: ❤️ 😍 🥰
        heart, hearts: ❤️ 💕 💙
        kiss, kisses, xoxo: 😘 💋
        hug, hugs: 🤗
        crush: 😍 🥰
        miss you, i miss you: 🥺 💕
        sweetheart, so sweet: 🥰 😊
        sad, so sad, upset, heartbroken: 😢 😞 🥺
        crying, i'm crying, tears: 😭 😢
        angry, furious, so mad: 😡 😠 🤬
        so sorry, i'm sorry, i'm so sorry, my bad, apologies: 🙏 😔 😅
        oops, whoops: 😅 🙈
        ugh, annoying, so annoying: 🙄 😩
        tired, so tired, exhausted: 😴 😩 🥱
        sleepy, sleep, good night, goodnight, sleep well, sweet dreams: 😴 🌙 💤
        bored, so bored, boring: 😑 🥱
        scared, scary, creepy: 😱 👻
        shocked, omg, no way: 😱 😮 🤯
        wow, amazing, incredible: 🤩 😮 ✨
        so cool, that's cool: 😎 🙌
        awesome, that's awesome: 🙌 🤩 🔥
        that's great, sounds great, that's perfect, good job, great job, well done, nice job, nice work, great work: 👏 🙌 👍
        thanks, thank you, thx, ty, tysm, grateful: 🙏 😊 ❤️
        pls, plz, pretty please: 🙏 🥺
        you're welcome, you are welcome: 😊 🤗
        congrats, congratulations: 🎉 👏 🥳
        bravo, applause: 👏 🙌
        sounds good, works for me: 👍 👌
        not sure, dunno, idk, no idea, who knows, shrug: 🤷 🤔
        hmm, hmmm: 🤔 💭
        good idea, great idea, an idea: 💡 🧠
        bye, bye bye, goodbye, cya: 👋 😘
        good morning: ☀️ 🌅 ☕
        good luck, lucky: 🍀 🤞
        fingers crossed, hope so, i hope so: 🤞 🙏
        i promise, pinky promise: 🤞 🤝
        fire, on fire: 🔥
        so hot: 🥵 🔥
        so cold, freezing: 🥶 ❄️
        sick, feeling sick, so sick: 🤒 🤢 😷
        mind blown, mindblown: 🤯
        so crazy, that's crazy, insane: 🤯 🤪
        so weird, that's weird: 🤨 😬
        awkward, cringe: 😬 🙈
        secret, shh: 🤫
        party, celebrate, celebration: 🎉 🥳 🎊
        birthday, happy birthday, bday, happy bday: 🎂 🥳 🎉
        happy new year: 🎆 🥂 🎉
        merry christmas, christmas, xmas: 🎄 🎅 🎁
        halloween, spooky: 🎃 👻
        thanksgiving: 🦃 🍂
        easter, happy easter: 🐣 🐰
        valentine's day: 💘 🌹
        diwali, happy diwali: 🪔 ✨
        wedding, married: 💍 👰 💒
        got engaged, we're engaged: 💍 🥂
        gift, gifts, presents: 🎁
        cheers: 🥂 🍻
        dance, dancing: 💃 🕺
        coffee, espresso, latte: ☕
        tea, matcha: 🍵
        beer, beers: 🍺 🍻
        wine: 🍷
        cocktail, cocktails: 🍸 🍹
        water: 💧 🚰
        juice: 🧃
        milk: 🥛
        champagne: 🍾 🥂
        pizza: 🍕
        burger, burgers: 🍔
        fries: 🍟
        taco, tacos: 🌮
        burrito: 🌯
        sushi: 🍣
        ramen, noodles: 🍜
        pasta, spaghetti: 🍝
        salad: 🥗
        sandwich, sandwiches: 🥪
        bread: 🍞
        cheese: 🧀
        egg, eggs: 🥚 🍳
        bacon: 🥓
        breakfast: 🍳 🥞 ☕
        lunch, dinner, food, hungry, starving: 🍽️ 😋
        yum, yummy, delicious, tasty: 😋 🤤
        cake: 🍰 🎂
        cookie, cookies: 🍪
        chocolate: 🍫
        ice cream: 🍦 🍨
        donut, donuts, doughnut: 🍩
        popcorn: 🍿
        candy: 🍬
        apples: 🍎
        banana, bananas: 🍌
        lemon, lemons: 🍋
        strawberry, strawberries: 🍓
        watermelon: 🍉
        avocado: 🥑
        grapes: 🍇
        pineapple: 🍍
        cherries: 🍒
        spicy: 🌶️ 🥵
        curry: 🍛
        rice: 🍚
        steak: 🥩
        chicken: 🍗 🐔
        dog, dogs, puppy: 🐶 🐕
        cat, cats, kitty, kitten: 🐱 🐈
        bird, birds: 🐦
        lion: 🦁
        tiger: 🐯
        monkey: 🐵 🙈
        horse, horses: 🐴
        unicorn: 🦄
        cow, cows: 🐮
        rabbit, bunny: 🐰
        fox: 🦊
        panda: 🐼
        bee, bees: 🐝
        butterfly, butterflies: 🦋
        snake: 🐍
        dragon: 🐉
        dinosaur: 🦖
        whale: 🐳
        penguin: 🐧
        flower, flowers: 💐 🌸
        roses: 🌹
        tree, trees: 🌳
        plants: 🌱 🌿
        sunny, sunshine: ☀️ 😎
        moon: 🌙
        magic, sparkle: ✨
        rain, raining, rainy: 🌧️ ☔
        snow, snowing: ❄️ ☃️
        thunder, thunderstorm, lightning: ⛈️ ⚡
        rainbow: 🌈
        cloudy: ☁️
        windy: 💨
        autumn: 🍂
        beach: 🏖️ 🌊
        ocean, sea, waves: 🌊
        mountain, mountains, hike, hiking: ⛰️ 🥾
        camping: 🏕️
        trip, vacation, holiday: ✈️ 🌴 🧳
        flight, plane, airport: ✈️
        the train: 🚆
        bus: 🚌
        car, driving: 🚗
        bike, cycling: 🚲
        taxi, uber: 🚕
        boat: ⛵
        hotel: 🏨
        rocket, shipped, ship it, to the moon: 🚀
        call me: 🤙 📞
        laptop, computer, coding: 💻
        robot, robots: 🤖
        all done, it's done: ✅ 🎉
        urgent: 🚨
        money, cash: 💰 💸 🤑
        shopping: 🛍️ 🛒
        we won, i won, you won, champion, champions, trophy: 🏆 🥇
        gym, workout: 💪 🏋️
        for a run: 🏃 💨
        football, soccer: ⚽ 🏈
        basketball: 🏀
        tennis: 🎾
        baseball: ⚾
        golf: ⛳
        cricket: 🏏
        yoga, meditate: 🧘
        swim, swimming: 🏊
        music, song, songs: 🎵 🎶
        sing, singing, karaoke: 🎤
        guitar: 🎸
        piano: 🎹
        headphones: 🎧
        movie, movies: 🎬 🍿
        gaming, video games: 🎮
        painting: 🎨
        photo, photos, camera: 📸
        books, reading: 📚 📖
        homework: 📚 ✏️
        graduation, graduated: 🎓
        baby: 👶 🍼
        family: 👨‍👩‍👧‍👦 ❤️
        king: 👑 🤴
        queen: 👑 👸
        doctor: 🩺
        hospital: 🏥
        medicine, pills: 💊
        police: 👮 🚓
        my keys: 🔑
        shower: 🚿
        cleaning: 🧹 🧼
        laundry: 🧺
        ghost: 👻
        alien, aliens: 👽
        poop: 💩
        skull, i'm dead, im dead: 💀 😂
        devil: 😈
        angel: 😇
        clown: 🤡
        zombie: 🧟
        genius: 🧠 🤓
        muscle: 💪
        pray, prayers, praying, amen: 🙏
        facepalm, smh: 🤦
        boom, explosion: 💥
        diamond, diamonds: 💎
        balloon, balloons: 🎈
        candle, candles: 🕯️
        """
    )
}

// Search vocabulary only. Neither the keys nor the expansions are display strings or preset metadata.
enum KaraokeSearchAliases {
    struct Family: Sendable {
        let triggers: [String]
        let concepts: [String]

        init(_ triggers: String, _ concepts: String) {
            self.triggers = triggers.split(separator: "|").map(String.init)
            self.concepts = concepts.split(separator: "|").map(String.init)
        }
    }

    static let families = [
        Family("celebrate|celebration|party|festive|new year", "firework|hanabi|confetti|festival|matsuri|spark|encore|spotlight"),
        Family("explosion|boom|blast", "fireball|firework|shockwave|impact|burst|shatter|cannon"),
        Family("fire|flame|burn", "fire|flame|ember|firework|magma|spicy|blaze|ki"),
        Family("cute|kawaii", "heart|cat|bunny|pastel|sparkle|bubble|sweet|sakura"),
        Family("magic|spell", "arcane|sigil|crystal|star|ribbon|wing|portal|magical"),
        Family("spooky|dark", "void|shadow|ghost|wisp|ink|eclipse"),
        Family("gundam|mobile suit|newtype|zeon|seed", "mecha|v fin|mono eye|solar drive|beam|cannon|wings|barrier|saber|hud"),
        Family("eva|angel", "octagonal|barrier|mecha|wings"),
        Family("dbz|saiyan|kamehameha", "ki aura|hyper energy beam|power up|star sphere|nimbus"),
        Family("naruto|ninja", "shuriken|kunai|fox|smoke|scroll"),
        Family("pokemon|pokeball", "capture capsule|lightning tail|pocket crest"),
        Family("sailor|mahou", "magical|moon brooch|ribbon|star|transformation"),
        Family("kamen rider|ryuki", "mirror world|shatter|spark"),
        Family("peaceful|calm|dreamy", "gentle|soft|mist|drift|pastel|quiet"),
        Family("romantic|love", "heart|romance|petal|blossom|sakura"),
        Family("vintage|nostalgia|nostalgic", "retro|pixel|vhs|arcade"),
        Family("battle|fight", "attack|action|slash|slam|strike|impact|shonen"),
        Family("nature|weather", "wind|rain|snow|leaf|blossom|water|sky|storm"),
        Family("robot|sci fi", "mecha|cyber|laser|terminal|hud"),
        Family("butterfly|butterflies", "flutter|swallowtail|morpho|chrysalis"),
        Family("mirror", "reflection|reflect|shatter"),
        Family("hanabi|firework|fireworks", "hanabi|firework"),
        Family("matsuri|festival", "matsuri|festival|lantern|taiko|hanabi"),
        Family("retro|8 bit", "retro|pixel|arcade|vhs"),
        // Movement numbers and shorthand expand only in the query.
        Family("m1|logroll", "baseline roll"),
        Family("m2|kickflip", "skateboard"),
        Family("m3|teleport", "blink"),
        Family("m4|trapeze", "rope swing"),
        Family("m5|zipline", "grapple"),
        Family("m6|lowgrav", "moon gravity"),
        Family("m7|boing", "pogo double"),
        Family("m8|bankshot", "ceiling ricochet"),
        Family("m9|throwback", "boomerang"),
        Family("m10|f0", "staircase"),
        Family("m11|passball", "catch"),
        Family("m12|highwire", "tightrope"),
        Family("m13|skydive", "parachute"),
        Family("m14|froghop", "leapfrog"),
        Family("m15|burrow", "tunnel"),
        Family("m16|leafdrop", "falling leaf"),
        Family("m17|dualhook", "wire and gas"),
        Family("m18|fig8", "figure eight weave"),
        Family("m19|powerslide", "bike slide"),
        Family("m20|hairpin", "gutter drift"),
        Family("m21|quickset", "quick set"),
        Family("m22|quadspin", "quad jump"),
        Family("m23|cloudride", "sky surf"),
        Family("m24|heli", "propeller hover"),
        Family("m25|airwalk", "air kicks"),
        Family("m26|ninjadash", "arms back sprint"),
        Family("m27|somersault", "time tumble"),
        Family("m28|antigrav", "never quite lands"),
        Family("m29|multiloc", "everywhere at once"),
        Family("m30|spinduel", "spinning clash"),
        Family("m31|waverun", "running on waves"),
        Family("m32|bullettime", "bullet dodge"),
        // 20e: line scenes
        Family("background|backdrop|scenery|stage", "line scene|stage backdrops|living scenes"),
        Family("starry|starfield|constellation|galaxy", "starlit|night sky|stars"),
        Family("city|cityscape|town|buildings", "skyline|windows|dusk"),
        Family("lampion|chochin|paper lantern", "festival lantern|canopy|lantern"),
        Family("concert lights|floodlight|limelight", "spotlight rig|center stage|beams"),
        Family("sea|surf|tide|beach", "ocean|swell|waves"),
        Family("synthwave|vaporwave|outrun", "cyber grid|horizon|neon"),
        Family("dashboard|control panel|lightbulb", "indicator lamps|cockpit"),
        Family("cogs|cogwheel|steampunk", "clockwork|brass gears"),
    ]
}

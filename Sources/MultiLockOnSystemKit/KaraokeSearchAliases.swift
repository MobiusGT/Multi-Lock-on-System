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
    ]
}

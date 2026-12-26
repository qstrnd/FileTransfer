import Foundation

public nonisolated struct NameGenerator {
    public init() {}

    public struct Identity {
        public let emoji: String
        public let name: String

        public init(emoji: String, name: String) {
            self.emoji = emoji
            self.name = name
        }
    }

    /// Picks a random emoji and a matching name in `language` (an app
    /// localization code such as "de" or "zh-Hans"). Languages without a word
    /// list fall back to English.
    public static func generate(language: String = "en") -> Identity {
        let entry = entries.randomElement()!
        let name = names(for: entry.emoji, language: language).randomElement()!
        return Identity(emoji: entry.emoji, name: name)
    }

    /// Every emoji the generator can pick.
    static var emojis: [String] { entries.map(\.emoji) }

    /// Every name the generator can pair with `emoji` in `language`.
    /// Translated names are whole phrases, so word order and
    /// adjective–noun agreement are right for each language.
    public static func names(for emoji: String, language: String) -> [String] {
        if let localized = localizedNames[language]?[emoji] {
            return localized
        }
        guard let entry = entries.first(where: { $0.emoji == emoji }) else { return [] }
        return entry.adjectives.map { "\($0) \(entry.noun)" }
    }

    private struct Entry {
        let emoji: String
        let noun: String
        let adjectives: [String]
    }

    private static let entries: [Entry] = [
        Entry(emoji: "🐟", noun: "Fish",      adjectives: ["Fantastic", "Silver",    "Deep",      "Dazzling",  "Slippery"]),
        Entry(emoji: "🦁", noun: "Lion",      adjectives: ["Brave",     "Roaring",   "Golden",    "Wild",      "Proud"]),
        Entry(emoji: "🐺", noun: "Wolf",      adjectives: ["Lone",      "Howling",   "Shadow",    "Silver",    "Fierce"]),
        Entry(emoji: "🦊", noun: "Fox",       adjectives: ["Clever",    "Swift",     "Cunning",   "Amber",     "Sly"]),
        Entry(emoji: "🐻", noun: "Bear",      adjectives: ["Mighty",    "Grizzled",  "Gentle",    "Bold",      "Snowy"]),
        Entry(emoji: "🦅", noun: "Eagle",     adjectives: ["Soaring",   "Noble",     "Keen",      "Sky",       "Swift"]),
        Entry(emoji: "🦋", noun: "Butterfly", adjectives: ["Vivid",     "Drifting",  "Jade",      "Crimson",   "Ethereal"]),
        Entry(emoji: "🐉", noun: "Dragon",    adjectives: ["Crimson",   "Ancient",   "Storm",     "Jade",      "Blazing"]),
        Entry(emoji: "🌟", noun: "Star",      adjectives: ["Radiant",   "Blazing",   "Cosmic",    "Brilliant", "Stellar"]),
        Entry(emoji: "🌊", noun: "Wave",      adjectives: ["Crashing",  "Deep",      "Azure",     "Roaring",   "Silent"]),
        Entry(emoji: "🌙", noun: "Moon",      adjectives: ["Crescent",  "Silver",    "Pale",      "Glowing",   "Midnight"]),
        Entry(emoji: "☄️", noun: "Comet",     adjectives: ["Blazing",   "Streaking", "Cosmic",    "Radiant",   "Swift"]),
        Entry(emoji: "🌺", noun: "Blossom",   adjectives: ["Cherry",    "Scarlet",   "Fragrant",  "Gentle",    "Spring"]),
        Entry(emoji: "🦩", noun: "Flamingo",  adjectives: ["Pink",      "Elegant",   "Graceful",  "Tropical",  "Rosy"]),
        Entry(emoji: "🐙", noun: "Octopus",   adjectives: ["Clever",    "Inky",      "Elusive",   "Deep",      "Crimson"]),
        Entry(emoji: "🦈", noun: "Shark",     adjectives: ["Silent",    "Deep",      "Phantom",   "Storm",     "Apex"]),
        Entry(emoji: "🌵", noun: "Cactus",    adjectives: ["Desert",    "Sturdy",    "Prickly",   "Ancient",   "Silent"]),
        Entry(emoji: "🦚", noun: "Peacock",   adjectives: ["Vivid",     "Royal",     "Shimmering","Proud",     "Dazzling"]),
        Entry(emoji: "🐬", noun: "Dolphin",   adjectives: ["Swift",     "Playful",   "Blue",      "Leaping",   "Sleek"]),
        Entry(emoji: "🦉", noun: "Owl",       adjectives: ["Wise",      "Silent",    "Midnight",  "Ancient",   "Keen"]),
        Entry(emoji: "🐆", noun: "Leopard",   adjectives: ["Spotted",   "Swift",     "Shadow",    "Sleek",     "Phantom"]),
        Entry(emoji: "🦜", noun: "Parrot",    adjectives: ["Vivid",     "Chatty",    "Tropical",  "Bright",    "Clever"]),
        Entry(emoji: "🐳", noun: "Whale",     adjectives: ["Gentle",    "Deep",      "Ancient",   "Drifting",  "Blue"]),
        Entry(emoji: "🦝", noun: "Raccoon",   adjectives: ["Clever",    "Masked",    "Sneaky",    "Nimble",    "Bold"]),
        Entry(emoji: "🌈", noun: "Rainbow",   adjectives: ["Vivid",     "Arching",   "Brilliant", "Fleeting",  "Radiant"]),
    ]
}

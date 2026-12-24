/// The pseudonym offered as the initial nickname of a new account (ios-app-foundation 2.1).
/// It only helps friends tell people apart; identity is always the internal user ID.
enum GeneratedNickname {
    static let modifiers = [
        "のんびり", "ほんわか", "にこにこ", "わくわく", "ふわふわ", "きらきら", "ぽかぽか", "うきうき",
        "すやすや", "もこもこ", "るんるん", "ほっこり", "てくてく", "もぐもぐ", "ゆったり", "はればれ",
    ]
    static let animals = [
        "カワウソ", "ペンギン", "アルパカ", "ハリネズミ", "コアラ", "ラッコ", "カピバラ", "フクロウ",
        "シマリス", "イルカ", "パンダ", "アザラシ", "ヒツジ", "ウサギ", "キツネ", "モモンガ",
    ]
    static let numbers = 10...99

    static func make(using generator: inout some RandomNumberGenerator) -> String {
        let modifier = modifiers[Int.random(in: modifiers.indices, using: &generator)]
        let animal = animals[Int.random(in: animals.indices, using: &generator)]
        return "\(modifier)\(animal)\(Int.random(in: numbers, using: &generator))"
    }
}

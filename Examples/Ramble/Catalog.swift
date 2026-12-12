import Foundation

enum Catalog {
  static let titles = [
    "The last light above Lake Moraine", "Running the ridge at first light",
    "A softer side of the desert", "Field notes from the blue hour",
    "A return to the high country", "The path around the headland",
    "Where the canyon opens up", "A weekend above the clouds"
  ]
  static let captions = [
    "We took the long way down. Just before the sun slipped behind the peaks, the lake went still.",
    "Five quiet miles, two startled hares and a flask of very strong coffee.",
    "I brought three colors and left the rest of the paint at camp. I think I’ll do that again.",
    "A study in cool shadows. The trail was almost empty by the time I got the ink out.",
    "The snow is still hanging on up here. These are the colors I want to remember.",
    "A salt breeze and the sound of the tide followed us all the way back to town.",
    "The sandstone looked like folded paper from this far up. A new print in progress.",
    "We slept through the rain and woke to an island of rock in a sea of mist."
  ]
  static let topics = ["Lakes", "Trails", "Desert", "Forests", "Alpine", "Coast", "Desert", "Alpine"]
  static let names = ["Mira Chen", "Theo Park", "Léa Silva", "Aiko Tan", "Sam Rossi", "Kai Reed", "Zoë Harper", "Imani Cole"]
  static let places = ["Banff, Alberta", "Bend, Oregon", "Sedona, Arizona", "Nikkō, Japan", "Dolomites, Italy", "Big Sur, California", "Moab, Utah", "Chamonix, France"]
  static let messages = ["Those layers of color are beautiful.", "I walked this trail last fall!", "Will there be a print?", "I love how you caught the light."]
  static func page(_ revision: Int, count: Int = 1200) -> Page {
    var authors: [Author] = []
    for i in 0..<128 {
      authors.append(Author(id: i, name: i == 127 ? "You" : names[i%8] + (i < 8 ? "" : " · \(i)"), home: places[i%8]))
    }
    var posts: [Post] = []
    for i in 0..<count {
      let k = i % 8
      let number = i / 8
      let title = titles[k] + (number == 0 ? "" : " / study \(number + 1)")
      let replies = Array(messages.prefix((i + 3) % 5))
      posts.append(Post(id: count-i, author: i%127, title: title, caption: captions[k], topic: topics[k],
                        art: k, minutes: i * 17 + 8, hearts: (i * 53 + 128 + revision * 3) % 391, replies: replies))
    }
    return Page(revision: revision, authors: authors, posts: posts)
  }
  static func images() throws -> [Data] {
    try (0..<8).map { index in
      let url = Bundle.main.bundleURL.appendingPathComponent("Art/\(index).jpg")
      return try Data(contentsOf: url)
    }
  }
}

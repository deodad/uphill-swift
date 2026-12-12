import Foundation
import ImageIO
import CoreGraphics

final class Pipeline {
  private let source: Archive
  private var page: Page
  private(set) var library: Library

  init(source: Archive, library: Library = Library()) throws {
    self.source = source
    self.library = library
    page = try JSONDecoder().decode(Page.self, from: source.page(0))
  }

  func load(_ revision: Int) throws {
    page = try JSONDecoder().decode(Page.self, from: source.page(revision))
  }

  func feed(_ shelf: Shelf, query: String, limit: Int) -> [Story] {
    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
    var items: [Story] = []
    for var post in library.posts + page.posts {
      guard let author = page.authors.first(where: { $0.id == post.author }) else { continue }
      if shelf == .saved && !library.saved.contains(post.id) { continue }
      if shelf == .following && !library.following.contains(post.author) { continue }
      if !text.isEmpty {
        let key = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
        let fields = [post.title, post.caption, post.topic, author.name, author.home]
        let haystack = fields.joined(separator: " ").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
        if !haystack.contains(key) { continue }
      }
      post.replies += library.replies[post.id] ?? []
      items.append(Story(post: post, author: author, saved: library.saved.contains(post.id), liked: library.likes.contains(post.id)))
    }
    items.sort {
      if shelf == .popular {
        let a = $0.likes + 3 * $0.post.replies.count
        let b = $1.likes + 3 * $1.post.replies.count
        if a != b { return a > b }
      }
      if $0.post.minutes != $1.post.minutes { return $0.post.minutes < $1.post.minutes }
      return $0.id > $1.id
    }
    return Array(items.prefix(max(0,limit)))
  }

  func detail(_ id: Int) -> Story? {
    feed(.latest, query: "", limit: Int.max).first { $0.id == id }
  }

  func picture(_ id: Int, pixels: Int) -> CGImage? {
    let data = source.image(id, revision: page.revision)
    guard let file = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: pixels
    ]
    return CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary)
  }

  func like(_ id: Int) {
    if !library.likes.insert(id).inserted { library.likes.remove(id) }
  }

  func save(_ id: Int) {
    if !library.saved.insert(id).inserted { library.saved.remove(id) }
  }

  func follow(_ author: Int) {
    if !library.following.insert(author).inserted { library.following.remove(author) }
  }

  func reply(_ text: String, to id: Int) {
    library.replies[id, default: []].append(text)
  }

  func publish(_ post: Post) { library.posts.insert(post, at: 0) }

  func trim() {}
}

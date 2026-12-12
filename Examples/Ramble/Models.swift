import Foundation
import CoreGraphics
import ImageIO

struct Author: Codable, Hashable {
  let id: Int
  let name: String
  let home: String
}

struct Post: Identifiable, Codable, Equatable {
  let id: Int
  let author: Int
  let title: String
  let caption: String
  let topic: String
  let art: Int?
  let minutes: Int
  var hearts: Int
  var replies: [String]
}

struct Page: Codable {
  let revision: Int
  let authors: [Author]
  let posts: [Post]
}

struct Story: Identifiable, Equatable {
  var id: Int { post.id }
  let post: Post
  let author: Author
  let saved, liked: Bool
  var likes: Int { post.hearts + (liked ? 1 : 0) }
}

enum Shelf: String, CaseIterable {
  case latest = "Latest", following = "Following", popular = "Popular", saved = "Saved"
}

struct Library: Codable {
  var likes: Set<Int> = []
  var saved: Set<Int> = []
  var following: Set<Int> = [0, 1, 4, 7]
  var posts: [Post] = []
  var replies: [Int: [String]] = [:]
}

// Local fixture transport. Page and media keys are immutable within a revision.
// Read counters represent payload demand, not a real network connection.
final class Archive {
  private let pages: [Data]
  private let images: [Data]
  private(set) var requests = 0
  private(set) var bytes = 0

  init(pages: [Page], images: [Data]) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    self.pages = try pages.map { try encoder.encode($0) }
    self.images = images
  }

  func page(_ revision: Int) -> Data { read(pages[revision]) }
  func image(_ id: Int, revision: Int) -> Data { read(images[(id + revision) % images.count]) }

  private func read(_ data: Data) -> Data {
    requests += 1
    bytes += data.count
    return data
  }
}

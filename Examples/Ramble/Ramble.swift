import SwiftUI
import UIKit

@main struct Ramble: App {
  var body: some Scene { WindowGroup { Reader() } }
}

@MainActor final class Network: ObservableObject {
  let pipeline: Pipeline
  @Published var generation = 0
  @Published var issue: String?
  private let key = "Ramble.library"
  private var revision = 0

  init() throws {
    let library = try UserDefaults.standard.data(forKey: key).map {
      try JSONDecoder().decode(Library.self, from: $0)
    } ?? Library()
    let pages = (0..<2).map { n in
      let p = Catalog.page(n)
      let posts = p.posts.map { post in
        Post(id: post.id, author: post.author, title: post.title, caption: post.caption,
             topic: post.topic, art: post.art.map { ($0 + 8 - n) % 8 },
             minutes: post.minutes, hearts: post.hearts, replies: post.replies)
      }
      return Page(revision: n, authors: p.authors, posts: posts)
    }
    pipeline = try Pipeline(source: Archive(pages: pages, images: Catalog.images()), library: library)
  }

  func edit(_ action: (Pipeline) -> Void) {
    action(pipeline)
    do { UserDefaults.standard.set(try JSONEncoder().encode(pipeline.library), forKey: key) }
    catch { issue = error.localizedDescription }
    generation += 1
  }

  func refresh() {
    do {
      try pipeline.load(1 - revision)
      revision = 1 - revision
      generation += 1
    } catch { issue = error.localizedDescription }
  }
}

struct Reader: View {
  @State private var model: Network?
  @State private var problem: String?
  var body: some View {
    Group {
      if let model { Home().environmentObject(model) }
      else if let problem {
        ContentUnavailableView("Couldn’t open Ramble", systemImage: "exclamationmark.triangle",
                               description: Text(problem))
      } else { ProgressView() }
    }
    .task {
      guard model == nil else { return }
      do { model = try Network() }
      catch { problem = error.localizedDescription }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      model?.pipeline.trim()
    }
  }
}

struct Home: View {
  @EnvironmentObject private var model: Network
  @State private var selection: Shelf = .latest
  @State private var query = ""
  @State private var searching = false
  @FocusState private var editing: Bool
  @State private var composing = false
  @State private var limit = 16
  @State private var path: [Int] = []
  @Environment(\.colorScheme) private var theme
  var body: some View {
    NavigationStack(path: $path) {
      VStack(spacing: 0) {
        HStack(spacing: 20) {
          Text("Ramble").font(.system(.largeTitle, design: .serif, weight: .bold)).tracking(-1)
          Spacer()
          Button {
            searching.toggle()
            if !searching { query = "" }
            editing = searching
          } label: { Image(systemName: searching ? "xmark" : "magnifyingglass") }
            .accessibilityLabel(searching ? "Close search" : "Search")
          Button { composing = true } label: {
            Image(systemName: "square.and.pencil")
          }.accessibilityLabel("New post")
        }
        .font(.title3.weight(.medium)).padding(.horizontal, 20).padding(.top, 4)
        if searching {
          TextField("Search posts, people and places", text: $query)
            .focused($editing).textFieldStyle(.roundedBorder).padding(.horizontal).padding(.top, 10)
            .accessibilityIdentifier("query")
        }
        HStack(spacing: 0) {
          ForEach(Shelf.allCases, id: \.self) { shelf in
            let selected = selection == shelf
            Button { selection = shelf } label: {
              Text(shelf.rawValue).font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay(alignment: .bottom) {
                  Capsule().frame(height: 2).opacity(selected ? 1 : 0)
                }.contentShape(Rectangle())
            }.accessibilityAddTraits(selected ? .isSelected : [])
          }
        }.padding(.horizontal, 12).padding(.top, 3)
        Divider()
        let results = model.pipeline.feed(selection, query: query, limit: limit)
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(results) { item in
              Card(story: item, full: false) { path.append(item.id) }
              Divider()
            }
            if results.count == limit {
              Button("Show more") { limit += 24 }.padding()
            }
          }
        }
        .id(selection.rawValue + "/" + query)
        .accessibilityIdentifier("feed")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { model.refresh() }
        .overlay {
          if results.isEmpty {
            ContentUnavailableView(query.isEmpty ? "Nothing here yet" : "No matches",
              systemImage: query.isEmpty ? "bookmark" : "magnifyingglass",
              description: Text(!query.isEmpty ? "Try another person, place or topic." :
                selection == .saved ? "Bookmark posts to read them here." : "Follow artists from their posts."))
          }
        }
      }
      .background(theme == .light ? Color(red: 0.993, green: 0.988, blue: 0.973) : Color(.systemBackground))
      .toolbar(.hidden, for: .navigationBar)
      .navigationDestination(for: Int.self) { id in Discussion(id: id) }
      .onChange(of: selection) { limit = 16 }
      .onChange(of: query) { limit = 16 }
      .sheet(isPresented: $composing) {
        Composer {
          selection = .latest; query = ""; searching = false
        }
      }
      .alert("Couldn’t update the feed", isPresented: Binding(get: { model.issue != nil },
        set: { if !$0 { model.issue = nil } })) { Button("OK") {} } message: { Text(model.issue ?? "") }
    }.tint(.primary)
  }
}

struct Card: View {
  @EnvironmentObject private var model: Network
  @Environment(\.displayScale) private var scale
  let story: Story
  let full: Bool
  let open: () -> Void

  var body: some View {
    let post = story.post
    let person = story.author
    let follows = model.pipeline.library.following.contains(person.id)
    VStack(alignment: .leading, spacing: 13) {
      HStack(spacing: 10) {
        let colors: [Color] = [.orange, .mint, .indigo, .pink, .teal]
        Text(person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined())
          .font(.caption.weight(.bold)).frame(width: 37, height: 37)
          .background(colors[person.id % colors.count].opacity(0.22), in: Circle()).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(person.name).font(.subheadline.bold())
          Text(person.id == 127 ? "Field notes" : person.home).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if full && person.id != 127 {
          Button(follows ? "Following" : "Follow") { model.edit { $0.follow(person.id) } }
            .buttonStyle(.bordered).font(.subheadline)
        } else {
          Text(post.minutes == 0 ? "Now" : post.minutes < 60 ? "\(post.minutes)m" :
              post.minutes < 1440 ? "\(post.minutes / 60)h" : "\(post.minutes / 1440)d")
            .font(.subheadline).foregroundStyle(.secondary)
        }
      }
      if full { content }
      else {
        Button(action: open) { content }.buttonStyle(.plain)
          .accessibilityIdentifier("post-\(post.id)")
      }
      HStack(spacing: 22) {
        Button { model.edit { $0.like(post.id) } } label: {
          Label("\(story.likes)", systemImage: story.liked ? "heart.fill" : "heart")
            .foregroundStyle(story.liked ? Color.red : Color.primary)
        }.accessibilityLabel(story.liked ? "Unlike" : "Like").accessibilityValue("\(story.likes)")
        Button(action: open) { Label("\(post.replies.count)", systemImage: "bubble.right") }
          .accessibilityLabel("Replies").accessibilityValue("\(post.replies.count)")
        Spacer()
        Button { model.edit { $0.save(post.id) } } label: {
          Image(systemName: story.saved ? "bookmark.fill" : "bookmark")
        }.accessibilityLabel(story.saved ? "Remove bookmark" : "Bookmark")
      }.font(.subheadline.weight(.medium)).imageScale(.large).frame(minHeight: 36)
    }
    .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 10)
  }

  var content: some View {
    VStack(alignment: .leading, spacing: 9) {
      if let art = story.post.art, let cg = model.pipeline.picture(art, pixels: Int(360 * scale)) {
        Image(decorative: cg, scale: scale).resizable().aspectRatio(1.5, contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 13)).padding(.bottom, 4)
      }
      Text(story.post.title).font(.system(.title2, design: .serif, weight: .bold)).tracking(-0.35)
      Text(story.post.caption).font(.body).lineSpacing(2).lineLimit(full ? nil : 3)
    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct Discussion: View {
  @EnvironmentObject private var model: Network
  @State private var response = ""
  @FocusState private var typing: Bool
  let id: Int
  var body: some View {
    ScrollView {
      if let item = model.pipeline.detail(id) {
        Card(story: item, full: true) { typing = true }
        Divider()
        VStack(alignment: .leading, spacing: 18) {
          Text("Replies").font(.headline)
          ForEach(Array(item.post.replies.enumerated()), id: \.offset) { _, reply in Text(reply) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding()
      }
    }.navigationTitle("Post").navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom) {
      HStack {
        TextField("Write a reply", text: $response, axis: .vertical).focused($typing)
        Button("Send") {
          model.edit { $0.reply(response, to: id) }
          response = ""; typing = false
        }.disabled(response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }.padding().background(.bar)
    }
  }
}

struct Composer: View {
  @EnvironmentObject private var model: Network
  @Environment(\.dismiss) private var dismiss
  @State private var title = ""
  @State private var text = ""
  let done: () -> Void
  var body: some View {
    NavigationStack {
      Form {
        TextField("Title", text: $title)
        TextField("Share a field note", text: $text, axis: .vertical).lineLimit(4...10)
      }.navigationTitle("New post").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Post") {
            let id = (model.pipeline.library.posts.first?.id ?? 1200) + 1
            model.edit { $0.publish(Post(id: id, author: 127, title: title, caption: text,
              topic: "Notes", art: nil, minutes: 0, hearts: 0, replies: [])) }
            done(); dismiss()
          }.disabled([title,text].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        }
      }
    }
  }
}

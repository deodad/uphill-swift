# Ramble

An offline SwiftUI network for illustrated field notes. Run the Ramble scheme on an iPhone simulator with iOS 17 or later. No account, API key or third-party package needed.

Browse Latest, Following and Popular. Search for a place or person, open a post, follow its author, reply, like or bookmark. Publish a note from the compose button. Pull down to switch between two local snapshots. Your actions stay on this installation. Nothing is uploaded.

## Measure it

From this directory with Xcode and a dedicated iPhone simulator, run:

```sh
swift run -c release --package-path ../.. uphill-swift
open .uphill/report.html
```

[uphill.json](uphill.json) points the launch and scroll tests at the feed. The system suite checks startup, resume, scrolling, accessibility and bundle size. A feed element appearing is not proof that every image is on screen. Use the same simulator and local state for both builds. The system suite can replace an existing install with this bundle ID.

## Try an optimization

Start with [Pipeline.swift](Pipeline.swift). There are no sleeps or simulated frame drops. The app handles 1,200 generated posts with ranking, accent-insensitive search, JPEG thumbnails and local edits. Eight illustrations recur across the feed. A cache that works here may behave differently with hundreds of unique photos.

Keep the ordered results, rendered pixels at every requested size and the local library intact, including after a refresh and memory warning. Measure the whole interaction, including any work moved to startup. The local [Archive](Models.swift) counts payload reads, not traffic over a cellular connection. The fixture data and illustration files are intentionally local and deterministic.

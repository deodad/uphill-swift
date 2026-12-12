import Foundation

private func escaped(_ text: String) -> String {
  text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

func number(_ value: Double) -> String {
  value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...(abs(value) < 0.01 ? 6 : 2))))
}

extension Report {
  var misses: [Metric] {
    metrics.filter(\.missed).sorted { ($0.score ?? 100) < ($1.score ?? 100) }
  }

  private var guidance: [String] {
    var lines = notes.filter { $0.hasPrefix("First frame unavailable") || $0.hasPrefix("Not compared:") }
    if let comparison = launchComparison {
      lines.append("Launch: \(comparison.verdict.rawValue). \(comparison.deltasMS.count) pairs, ±\(number(comparison.toleranceMS)) ms per pair.")
    }
    let mixed = metrics.filter(\.mixed).count
    if mixed > 0 {
      lines.append("\(mixed) mixed result\(mixed == 1 ? "" : "s"). Samples crossed the budget. Repeat on the same host before calling a regression.")
    }
    return lines
  }

  func write(to output: URL, changes: [String: Double], compact: Bool = false) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    var saved = self
    saved.changes = changes.isEmpty ? nil : changes
    saved.score = projectScore
    saved.ranked = errors.isEmpty ? opportunities : nil
    try saved.markdown().write(to: output.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
    try encoder.encode(saved).write(to: output.appendingPathComponent("report.json"), options: .atomic)
    let url = output.appendingPathComponent("report.html")
    try html(changes).write(to: url, atomically: true, encoding: .utf8)
    if compact {
      for line in saved.brief { print(line) }
      for line in guidance where !line.hasPrefix("Launch:") { print(line) }
      return
    }
    print("\(app) · \(device)")
    if let probeComparison {
      print(probeComparison.headline)
      print(probeComparison.detail)
    }
    if let projectScore { print("Project score: \(number(projectScore))/100") }
    for change in acceptedChanges ?? [] { print("Since acceptance: \(change)") }
    if let delta = metrics.first(where: { $0.key == "Startup / Paired difference" }), launchComparison != nil {
      print("Median paired change: \(delta.value > 0 ? "+" : "")\(number(delta.value)) ms")
    } else {
      print("\(metrics.count) measurements · \(misses.count) over budget · \(errors.count) errors")
    }
    for line in guidance { print(line) }
    for metric in metrics where metric.group == "Startup" && metric.target != nil {
      print("  \(metric.key): \(number(metric.value)) \(metric.unit) · \(metric.samples.count) sample\(metric.samples.count == 1 ? "" : "s") · budget \(number(metric.target ?? 0))")
    }
    if errors.isEmpty {
      for item in opportunities.prefix(5) {
        print("  +\(number(item.points)) pts · \(item.key): \(number(item.value)) → \(number(item.target)) \(item.unit)")
        print("    \(item.advice)")
      }
    }
    for metric in metrics where metric.mixed {
      print("  Mixed: \(metric.key) · \(number(metric.samples.min() ?? 0))–\(number(metric.samples.max() ?? 0)) \(metric.unit)")
    }
    for message in errors { print("Failed: \(message)") }
    print("Report: \(url.path)")
  }

  func html(_ changes: [String: Double]) -> String {
    let groups = Dictionary(grouping: metrics, by: \.group)
    let order = ["Startup", "Responsiveness", "Smoothness", "Efficiency", "Footprint", "Network", "Quality"]
    let names = order.filter { groups[$0] != nil } + groups.keys.filter { !order.contains($0) }.sorted()
    let count = metrics.filter { $0.target != nil }.count
    let over = misses
    let comparison = !changes.isEmpty
    let incomplete = count == 0 ? "Incomplete · No budgets set" : "Incomplete"
    let summary = !errors.isEmpty ? incomplete : probeComparison?.verdict.rawValue.capitalized ?? launchComparison?.verdict.rawValue.capitalized ??
      (count == 0 ? "No budgets set" : "\(over.count) of \(count) over budget")
    var gauges = "", sections = ""
    for (index, name) in names.enumerated() {
      let rows = groups[name] ?? []
      let scores = rows.compactMap(\.score)
      if !scores.isEmpty {
        let score = Int((scores.reduce(0, +) / Double(scores.count)).rounded())
        let color = score >= 90 ? "good" : score >= 50 ? "fair" : "poor"
        gauges += """
          <a class="gauge \(color)" href="#group-\(index)">
            <span class="ring">
              <svg aria-hidden="true" viewBox="0 0 100 100">
                <circle cx="50" cy="50" r="45"/>
                <circle cx="50" cy="50" r="45" opacity="\(score == 0 ? 0 : 1)" pathLength="100" stroke-dasharray="\(score) 100"/>
              </svg>\(score)
            </span>\(escaped(name))
          </a>
          """
      }
      sections += """
        <section id="group-\(index)"><h2>\(escaped(name))</h2>
        <div class="table"><table><thead><tr><th>Metric</th><th>Value</th><th>Budget</th>\(comparison ? "<th>Change</th>" : "")</tr></thead><tbody>
        """
      for m in rows.sorted(by: { $0.missed != $1.missed ? $0.missed : $0.name < $1.name }) {
        let delta = changes[m.key].map { ($0 > 0 ? "+" : "") + number($0) } ?? "—"
        let spread: String
        if m.samples.count > 1, let low = m.samples.min(), let high = m.samples.max() {
          let flag = m.mixed ? "<strong>Mixed</strong> · " : ""
          spread = "<small>\(flag)\(m.samples.count) samples · \(number(low))–\(number(high)) \(escaped(m.unit))</small>"
        } else { spread = "" }
        let samples = m.samples.map(number).joined(separator: ", ")
        let budget = m.target.map(number) ?? "—"
        let advice = m.advice.isEmpty ? "" : "<p>\(escaped(m.advice))</p>"
        sections += """
          <tr><td><details><summary>\(escaped(m.name))</summary><p>Samples (\(escaped(m.unit))): \(samples)</p>\(advice)</details>\(spread)</td>
          <td class="\(m.missed ? "poor" : "")">\(m.missed ? "↑ " : "")\(number(m.value)) \(escaped(m.unit))</td>
          <td>\(budget)</td>\(comparison ? "<td>\(delta)</td>" : "")</tr>
          """
      }
      sections += "</tbody></table></div></section>"
    }

    var body = """
      <header><b><svg xmlns="http://www.w3.org/2000/svg" width="66" height="48" viewBox="0 0 66 48" fill="none"><path d="M0 43 22 5h11L11 43Z" fill="#ff9b44"/><path d="M16 43 38 5h11L27 43Z" fill="#ff642d"/><path d="m32 43 19.5-33.7L66 34.5 61 43 51.5 27 42 43Z" fill="#ed3c20"/></svg> Uphill Swift</b><time>\(escaped(measuredAt.ISO8601Format().replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: " UTC")))</time></header>
      <div class="identity"><div><h1>\(escaped(app))</h1>
      <p>\(escaped(device)) · \(escaped(build))</p></div>
      <div class="totals">\(metrics.count) measurements<br><b>\(summary)</b></div></div>
      """
    if !errors.isEmpty {
      body += "<aside><strong>Partial results</strong>"
      for error in errors { body += "<p>\(escaped(error))</p>" }
      body += "</aside>"
    }
    for line in guidance { body += "<p class='notice'>\(escaped(line))</p>" }
    if let changes = acceptedChanges {
      body += "<section><h2>Since acceptance</h2>"
      if changes.isEmpty { body += "<p>Exact measurements match.</p>" }
      for line in changes { body += "<p>\(escaped(line))</p>" }
      body += "</section>"
    }
    if let pairs = probeComparison {
      let tone = pairs.verdict == .faster ? "good" : pairs.verdict == .slower ? "poor" : "fair"
      let maxChange = max(pairs.deltas.map(abs).max() ?? 0, 0.000001)
      body += """
        <section class="comparison \(tone)">
        <small>\(escaped(pairs.key))</small>
        <h2>\(number(Metric("", "", pairs.base, "ms").median)) → \(number(Metric("", "", pairs.candidate, "ms").median)) ms</h2>
        <p>\(escaped(pairs.detail))</p>
        """
      if !pairs.checks.isEmpty { body += "<p>Matched in every pair: \(escaped(pairs.checks.joined(separator: ", ")))</p>" }
      let expanded = pairs.base.count <= 8 ? " open" : ""
      body += "<details\(expanded)><summary>\(pairs.base.count) pairs · candidate minus base</summary>"
      for (i, delta) in pairs.deltas.enumerated() {
        let color = abs(delta) <= pairs.toleranceMS ? "dim" : delta < 0 ? "good" : "poor"
        let width = abs(delta) / maxChange * 50
        let left = delta < 0 ? 50 - width : 50
        body += """
          <div class="trial \(color)">
            <small>\(i+1) · \(i.isMultiple(of: 2) ? "AB" : "BA")</small>
            <span>\(number(pairs.base[i])) → \(number(pairs.candidate[i]))</span>
            <span class="axis" aria-hidden="true"><i style="left:\(left)%;width:\(width)%"></i></span>
            <b>\(delta > 0 ? "+" : "")\(number(delta)) ms</b>
          </div>
          """
      }
      body += "</details><p>A = base, B = candidate. Order alternates. Each row shows base → candidate in milliseconds.</p></section>"
    }
    if let pairs = launchComparison {
      let limit = pairs.toleranceMS
      if let median = metrics.first(where: { $0.key == "Startup / Paired difference" })?.value {
        let sign = median > 0 ? "+" : ""
        body += "<section><h2>Median change: \(sign)\(number(median)) ms</h2>"
      } else {
        body += "<section><h2>Candidate minus base</h2>"
      }
      for (index, delta) in pairs.deltasMS.enumerated() {
        let sign = delta > 0 ? "+" : ""
        let direction = delta > limit ? "Slower" : delta < -limit ? "Faster" : "Within tolerance"
        let tone = delta > limit ? "poor" : delta < -limit ? "good" : ""
        let order = index.isMultiple(of: 2) ? "Base first" : "Candidate first"
        body += """
          <div class="pair \(tone)"><span>Pair \(index + 1) <small>\(order)</small></span>
          <span>\(direction)</span><b>\(sign)\(number(delta)) ms</b></div>
          """
      }
      body += "</section>"
    }
    if let projectScore {
      let title = probeComparison == nil ? "Project score" : "Candidate score"
      body += "<p class='project'>\(title) <b>\(number(projectScore))</b> / 100</p>"
    }
    if !gauges.isEmpty {
      body += """
        <nav aria-label="Scores by group">\(gauges)</nav>
        <div class="scale"><span class="poor">0–49</span><span class="fair">50–89</span><span class="good">90–100</span></div>
        """
    }
    if !over.isEmpty && errors.isEmpty {
      let ranked = opportunities
      body += "<section><h2>What to improve next</h2>"
      for item in ranked.prefix(5) {
        guard let m = metrics.first(where: { $0.key == item.key }) else { continue }
        guard let target = m.target, let index = names.firstIndex(of: m.group) else { continue }
        let percent = min(100, item.points / max(ranked.first?.points ?? 1, 0.000001) * 100)
        body += """
          <a class="opportunity" href="#group-\(index)">
            <span class="points">+\(number(item.points)) pts<span class="bar" aria-hidden="true"><i style="width:\(percent)%"></i></span></span>
            <span class="label"><b>\(escaped(m.name))</b><small>\(escaped(m.group))</small></span>
            <span class="reading">\(number(m.value)) \(escaped(m.unit)) <span aria-label="target">→</span> \(number(target)) \(escaped(m.unit))</span>
          </a>
          """
        body += "<p class='advice'>\(item.mixed ? "Mixed samples. " : "")\(escaped(item.advice))</p>"
      }
      if over.count > 5 { body += "<p>See \(over.count - 5) more in the measurements below.</p>" }
      body += "</section>"
    }
    body += sections
    body += """
      <footer><h2>Reading the report</h2>
      <p>Expand a metric to see its samples. Values are medians, except failure counts show the worst run.</p>
      """
    if !gauges.isEmpty {
      body += "<p>Each score averages the metrics with budgets in that group. Meeting a positive budget scores 90. Twice the budget scores 50. A zero budget scores 100 or 0. The project score averages scored groups. Points estimate the gain from reaching one budget with everything else unchanged.</p>"
    }
    if comparison { body += "<p>Change is the current value minus the matching baseline, in the same units.</p>" }
    for note in notes where !guidance.contains(note) { body += "<p>\(escaped(note))</p>" }
    body += "</footer>"
    return """
    <!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Uphill Swift — \(escaped(app))</title>
    <style>\(Self.styles)</style><body>\(body)</body></html>
    """
  }

  private static let styles = """
    :root {
      color-scheme:light dark;
      --paper:light-dark(#fff,#101114);
      --ink:light-dark(#17191e,#f3f4f6);
      --dim:light-dark(#626773,#a6adbb);
      --rule:light-dark(#e4e6ea,#30333b);
      --soft:light-dark(#f5f6f8,#1c1f25);
      --red:light-dark(#c2342b,#ff776b);
      --amber:light-dark(#a15a00,#ffb74e);
      --green:light-dark(#007b51,#45da9c);
    }
    body {
      max-width:960px;margin:auto;padding:24px 5% 80px;
      font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,sans-serif;
      font-variant-numeric:tabular-nums;overflow-wrap:anywhere;
      background:var(--paper);color:var(--ink);
    }
    a {color:inherit;text-decoration:none}
    header,.identity {display:flex;justify-content:space-between;align-items:center;gap:14px}
    header {border-bottom:1px solid var(--rule);padding-bottom:18px}
    header b {display:flex;align-items:center;gap:10px;letter-spacing:-.04em;font-size:19px}
    header svg {width:32px;height:24px}
    time,small {font-size:13px;color:var(--dim)}
    .identity {margin:28px 0;align-items:baseline}
    h1,h2,p {margin:0}
    h1 {font-size:clamp(22px,3.4vw,32px);letter-spacing:-.045em;line-height:1.25}
    h2 {margin-bottom:12px;letter-spacing:-.03em;font-size:21px}
    p {color:var(--dim);margin-top:6px;font-size:14px}
    .totals {color:var(--dim);font-size:14px;flex:none;text-align:right}
    .totals b {color:var(--ink);font-weight:600}
    aside {padding:16px;border-left:3px solid var(--red);background:var(--soft)}
    nav,.scale {display:flex;justify-content:center;flex-wrap:wrap}
    nav {gap:28px 6px;margin:40px auto 24px}
    .gauge {display:grid;justify-items:center;gap:10px;min-width:112px;max-width:168px;flex:1 1 116px;font-weight:550;font-size:14px}
    .ring {
      position:relative;display:grid;place-items:center;width:96px;height:96px;
      color:var(--tone);font-size:33px;font-weight:600;letter-spacing:-.05em;
    }
    .ring svg {position:absolute;inset:0;transform:rotate(-90deg);fill:none;stroke:currentColor;stroke-width:7}
    .ring circle:first-child {opacity:.14}
    .ring circle:last-child {stroke-linecap:round}
    .gauge:hover,.opportunity:hover b,summary:hover {text-decoration:underline;text-underline-offset:3px}
    .good {--tone:var(--green)}
    .fair {--tone:var(--amber)}
    .poor {--tone:var(--red)}
    .scale {font-size:12px;gap:20px;color:var(--dim);align-items:center}
    .scale span:before {content:"";display:inline-block;width:8px;height:8px;border-radius:50%;background:var(--tone);margin-right:6px}
    section,footer {margin-top:36px;scroll-margin-top:24px}
    .opportunity {display:grid;grid-template-columns:16% 1fr auto;align-items:center;gap:20px;padding:16px 0;border-top:1px solid var(--rule)}
    .comparison {padding:20px;background:var(--soft);border-radius:12px}
    .comparison h2 {font-size:28px;letter-spacing:-.04em;margin:4px 0;color:var(--tone)}
    .comparison details {margin-top:16px}
    .comparison summary {font-weight:550;padding-bottom:10px}
    .trial {display:grid;grid-template-columns:66px 160px 1fr 112px;align-items:center;gap:12px;border-top:1px solid var(--rule);padding:7px 0;font-size:14px}
    .trial b {text-align:right;color:var(--tone)}
    .trial.dim {--tone:var(--dim)}
    .axis {position:relative;height:8px}
    .axis:before {content:"";position:absolute;left:50%;height:14px;top:-3px;width:1px;background:var(--dim)}
    .axis i {position:absolute;height:100%;border-radius:3px;background:var(--tone)}
    .project {text-align:center;color:var(--ink);margin-top:28px}
    .project b {font-size:20px;margin-left:6px}
    .project + nav {margin-top:16px}
    .points {font-weight:600;font-size:13px;color:var(--amber)}
    .points .bar {margin-top:6px;display:block}
    .bar,.bar i {display:block;display:block;height:7px;border-radius:4px;background:var(--rule)}
    .bar i {background:linear-gradient(90deg,#ff993d,#ff502b)}
    .label b {font-weight:600;margin-right:12px}
    .reading {font-weight:550;text-align:right}
    .reading span {color:var(--dim);padding:0 6px}
    .advice {margin:-8px 0 16px calc(16% + 20px)}
    .table {overflow:auto}
    table {border-collapse:collapse;width:100%;font-size:14px}
    td,th {text-align:right;vertical-align:top;padding:12px 10px;border-bottom:1px solid var(--rule);white-space:nowrap}
    th {font-weight:500;background:var(--soft);color:var(--dim)}
    th:first-child,td:first-child {text-align:left;white-space:normal;width:55%;min-width:128px}
    td.poor {color:var(--red);font-weight:600}
    .pair {display:grid;grid-template-columns:1.4fr 1fr 1fr;gap:8px;align-items:center;padding:10px 0;border-top:1px solid var(--rule)}
    .pair b,.pair span+span {text-align:right;color:var(--tone,var(--dim))}
    .pair small {display:inline-block;margin-left:6px}
    @media(max-width:640px) {.pair {font-size:13px}.pair small {display:block;margin-left:0}}
    td small {display:block;margin:4px 0 0 16px;font-size:12px}
    td small strong {color:var(--amber)}
    .notice {background:var(--soft);padding:12px 16px;border-radius:6px}
    summary {cursor:pointer}
    details p {margin:6px 0 2px 16px}
    footer {border-top:1px solid var(--rule);padding-top:24px}
    @media(max-width:640px) {
      body {padding:18px 16px 48px}
      header b {font-size:16px;gap:6px}
      header svg {width:25px}
      time {font-size:11px;text-align:right;max-width:100px}
      .identity {display:block;margin:20px 0}
      .totals {text-align:left;margin-top:8px}
      .totals br {display:none}
      .totals b {margin-left:10px}
      nav {margin:28px auto 20px;gap:22px 0}
      .gauge {flex-basis:33%;min-width:110px;font-size:12px}
      .ring {width:74px;height:74px;font-size:25px}
      .comparison {padding:12px}
      .comparison h2 {font-size:23px}
      .trial {grid-template-columns:52px 1fr auto;gap:4px;font-size:12px}
      .axis {display:none}
      .trial small {font-size:11px}
      .opportunity {grid-template-columns:1fr auto;gap:6px 12px;font-size:14px}
      .points {grid-column:1/-1}
      .points .bar {display:none}
      .bar {display:none}
      .label small {display:block}
      .reading span {padding:0 1px}
      .advice {margin-left:0}
      table {font-size:12px}
      td,th {padding:10px 4px}
    }
    """
}

import Foundation

private func escaped(_ text: String) -> String {
  text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

private func number(_ value: Double) -> String {
  value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...2)))
}

extension Report {
  var misses: [Metric] {
    metrics.filter(\.missed).sorted { ($0.score ?? 100) < ($1.score ?? 100) }
  }

  func write(to output: URL, changes: [String: Double]) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    try encoder.encode(self).write(to: output.appendingPathComponent("report.json"), options: .atomic)
    let url = output.appendingPathComponent("report.html")
    try html(changes).write(to: url, atomically: true, encoding: .utf8)
    print("\(app) · \(device)")
    print("\(metrics.count) measurements · \(misses.count) over budget · \(errors.count) errors")
    for metric in misses.prefix(8) {
      print("  \(metric.key): \(number(metric.value)) \(metric.unit) (budget \(number(metric.target ?? 0)))")
    }
    for message in errors { print("Failed: \(message)") }
    print("Report: \(url.path)")
  }

  func html(_ changes: [String: Double]) -> String {
    let results = metrics.filter { $0.target != nil }
    let status = errors.isEmpty ? "Results" : "Partial results"
    var body = """
      <header>Uphill Swift<span>\(escaped(measuredAt.ISO8601Format()))</span></header>
      <h1>\(escaped(app))</h1><p>\(escaped(device)) · \(escaped(build))</p>
      <h2>\(status)</h2><strong>\(metrics.count) measurements</strong> · \(misses.count) of \(results.count) over budget
      """
    for error in errors { body += "<p class='bad'>\(escaped(error))</p>" }
    if !misses.isEmpty {
      body += "<h2>Where to start</h2>"
      for m in misses.prefix(5) {
        body += "<article><b>\(escaped(m.name))</b> · \(number(m.value)) \(escaped(m.unit)) against \(number(m.target ?? 0))"
        if !m.advice.isEmpty { body += "<p>\(escaped(m.advice))</p>" }
        body += "</article>"
      }
    }
    body += "<p>Values are medians, except failure counts show the worst run. Expand a measurement for samples. Δ is the change from a matching baseline. An empty budget means observation only.</p>"
    for group in Set(metrics.map(\.group)).sorted() {
      let rows = metrics.filter { $0.group == group }
      body += "<h2>\(escaped(group))</h2><div><table><thead><tr><th>Metric</th><th>Value</th><th>Budget</th><th>Δ</th></tr></thead><tbody>"
      for m in rows.sorted(by: { $0.missed != $1.missed ? $0.missed : $0.name < $1.name }) {
        let delta = changes[m.key].map { ($0 > 0 ? "+" : "") + number($0) } ?? "—"
        let samples = m.samples.map(number).joined(separator: ", ")
        let budget = m.target.map(number) ?? "—"
        let advice = m.advice.isEmpty ? "" : "<p>\(escaped(m.advice))</p>"
        body += """
          <tr><td><details><summary>\(escaped(m.name))</summary><p>Samples: \(samples)</p>\(advice)</details></td>
          <td class="\(m.missed ? "bad" : "")">\(m.missed ? "↑ " : "")\(number(m.value)) \(escaped(m.unit))</td>
          <td>\(budget)</td><td>\(delta)</td></tr>
          """
      }
      body += "</tbody></table></div>"
    }
    for note in notes { body += "<p>\(escaped(note))</p>" }
    return """
    <!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Uphill Swift — \(escaped(app))</title>
    <style>
    :root{color-scheme:light dark;--line:light-dark(#dedede,#393939);--dim:light-dark(#626262,#b7b7b7)}
    body{max-width:940px;margin:auto;padding:36px 5vw 80px;font:15px/1.5 system-ui;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
    header{display:flex;justify-content:space-between;gap:10px;font-weight:600;border-bottom:1px solid var(--line);padding-bottom:16px}
    span,p{color:var(--dim);font-size:14px;font-weight:400;margin:6px 0 12px}
    h1{margin:40px 0 0;line-height:1.2;font-size:clamp(23px,4vw,36px);letter-spacing:-.04em}
    h2{font-size:20px;margin:36px 0 12px;letter-spacing:-.02em}
    article{padding:12px 0;border-top:1px solid var(--line)}article p{margin-bottom:0}
    div{overflow:auto}table{border-collapse:collapse;width:100%;font-size:14px}
    td,th{text-align:right;vertical-align:top;padding:10px 6px;border-bottom:1px solid var(--line);white-space:nowrap}
    th{color:var(--dim);font-weight:500}td:first-child,th:first-child{text-align:left;padding-left:0;white-space:normal;width:55%;min-width:128px}
    summary{cursor:pointer}.bad{color:light-dark(#b23216,#ff987d);font-weight:600}
    @media(max-width:600px){body{padding:20px 14px}table,span{font-size:12px}td,th{padding:9px 3px}}
    </style><body>\(body)</body></html>
    """
  }
}

import Foundation

struct Calibration: Codable {
  let effectMS: Double
  let baseline: ProbeComparison
  let runs: Int
  let estimatedChance: Double

  init(baseline: ProbeComparison, effectMS: Double) throws {
    guard baseline.base.count == 12, effectMS.isFinite, effectMS > baseline.toleranceMS else {
      throw Failure("Calibrate with twelve reference pairs and an expected saving above the tolerance.")
    }
    guard baseline.verdict != .faster && baseline.verdict != .slower else {
      throw Failure("Two copies of the reference differ consistently. Check the fixture and simulator before measuring candidates.")
    }
    self.effectMS = effectMS
    self.baseline = baseline
    let rates = [0, 1].map { start in
      let wins = stride(from: start, to: 12, by: 2).filter { baseline.deltas[$0] - effectMS < -baseline.toleranceMS }
      return Double(wins.count + 1) / 8
    }
    // Conservative for even strata: require a strict majority beyond the threshold in each order.
    func chance(_ n: Int) -> Double {
      let half = n / 2
      func probabilities(_ p: Double) -> [Double] {
        var values = [1.0]
        for _ in 0..<half {
          values.append(0)
          for index in values.indices.reversed() {
            values[index] = values[index] * (1 - p) + (index > 0 ? values[index - 1] * p : 0)
          }
        }
        return values
      }
      let a = probabilities(rates[0]), b = probabilities(rates[1])
      let minimum = ProbeComparison.requiredWins(n)
      var probability = 0.0
      for i in (half / 2 + 1)...half {
        for j in (half / 2 + 1)...half where i + j >= minimum {
          probability += a[i] * b[j]
        }
      }
      return probability * probability
    }
    var best = 12, probability = chance(12)
    for n in stride(from: 14, through: 30, by: 2) {
      if probability >= 0.8 { break }
      let p = chance(n)
      if p > probability { best = n; probability = p }
    }
    runs = best
    estimatedChance = probability
  }

  var summary: String {
    let warning = estimatedChance < 0.8 ? " No tested count reached 80%. Reduce noise or target a larger change." : ""
    return "Reference vs itself: \(baseline.byOrder)\n\(runs) pairs per stage. Model estimate for a \(number(effectMS)) ms saving to pass both stages: \(number(estimatedChance * 100))%.\(warning)"
  }
}

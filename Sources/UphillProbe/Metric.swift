import Foundation

public struct Metric: Codable, Sendable {
  public let group: String
  public let name: String
  public let unit: String
  public let target: Double?
  public let advice: String
  public let samples: [Double]

  public init(_ group: String, _ name: String, _ value: Double, _ unit: String, target: Double? = nil, advice: String = "") {
    self.init(group, name, [value], unit, target: target, advice: advice)
  }

  public init(_ group: String, _ name: String, _ samples: [Double], _ unit: String, target: Double? = nil, advice: String = "") {
    self.group = group
    self.name = name
    self.samples = samples
    self.unit = unit
    self.target = target
    self.advice = advice
  }
}

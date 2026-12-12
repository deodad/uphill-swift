import Foundation

struct Schemes: Decodable {
  struct Container: Decodable { let schemes: [String] }
  let project, workspace: Container?

  static func project(in files: [URL]) throws -> URL {
    let candidates = files.filter { ["xcodeproj", "xcworkspace"].contains($0.pathExtension) }
    if candidates.count == 1 { return candidates[0] }
    if candidates.count == 2, let workspace = candidates.first(where: { $0.pathExtension == "xcworkspace" }),
       candidates.allSatisfy({ $0.deletingPathExtension().lastPathComponent == workspace.deletingPathExtension().lastPathComponent }) {
      return workspace
    }
    let list = candidates.map(\.lastPathComponent).sorted().joined(separator: ", ")
    let problem = candidates.isEmpty ? "No Xcode project or workspace here." : "Found \(list)."
    throw Failure("\(problem) Use --project <path> or --app <simulator.app>.")
  }

  func select(_ name: String) throws -> String {
    let names = (workspace ?? project)?.schemes.sorted() ?? []
    let ios = names.filter { $0.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).last == "ios" }
    if let match = names.first(where: { $0 == name }) { return match }
    if ios.count == 1 { return ios[0] }
    if names.count == 1 { return names[0] }
    let choices = names.isEmpty ? "Share the iOS app scheme in Xcode." : "Available: " + names.joined(separator: ", ")
    throw Failure("Choose the app with --scheme <name>. \(choices)")
  }
}

struct BuildTarget: Decodable {
  struct Settings: Decodable {
    let TARGET_BUILD_DIR, FULL_PRODUCT_NAME, PRODUCT_TYPE, PLATFORM_NAME: String?
    let SDKROOT, IPHONEOS_DEPLOYMENT_TARGET: String?
  }
  let buildSettings: Settings

  static func minimum(in sdk: String) -> String? {
    struct SDK: Decodable {
      struct Platform: Decodable { let ValidDeploymentTargets: [String] }
      let SupportedTargets: [String: Platform]
    }
    let url = URL(fileURLWithPath: sdk).appendingPathComponent("SDKSettings.json")
    guard let data = try? Data(contentsOf: url), let info = try? JSONDecoder().decode(SDK.self, from: data) else { return nil }
    return info.SupportedTargets["iphonesimulator"]?.ValidDeploymentTargets.min {
      $0.compare($1, options: .numeric) == .orderedAscending
    }
  }

  static func checkDeployment(_ target: String, minimum: String) throws {
    guard target.compare(minimum, options: .numeric) != .orderedAscending else {
      throw Failure("This app targets iOS \(target). The simulator SDK starts at \(minimum). Retry with --deployment-target \(minimum) for this build only, or pass --app <simulator.app>. No project files were changed.")
    }
  }
}

// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ProjectShelf", platforms: [.macOS(.v14)], products: [.executable(name: "ProjectShelf", targets: ["ProjectShelf"])], targets: [.executableTarget(name: "ProjectShelf")], swiftLanguageModes: [.v5])

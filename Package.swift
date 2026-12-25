// swift-tools-version: 5.9
import PackageDescription
let package = Package(name:"Codori", platforms:[.macOS(.v14)], products:[.executable(name:"Codori",targets:["Codori"])], targets:[.executableTarget(name:"Codori"), .testTarget(name:"CodoriTests",dependencies:["Codori"])])

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PrompterCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "PrompterCore", targets: ["PrompterCore"])],
    targets: [
        .target(name: "PrompterCore"),
        .testTarget(name: "PrompterCoreTests", dependencies: ["PrompterCore"]),
    ]
)

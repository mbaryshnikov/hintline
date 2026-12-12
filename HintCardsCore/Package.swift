// swift-tools-version:5.9
import PackageDescription

// Flashcards shared by Hintline (Mac) and the Hint Cards app (iPhone/iPad):
// card model, FSRS scheduling, storage as JSON in iCloud Drive, review and list screens.
let package = Package(
    name: "HintCardsCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "HintCardsCore", targets: ["HintCardsCore"])],
    targets: [.target(name: "HintCardsCore", path: "Sources/HintCardsCore",
                      resources: [.copy("Languages"), .copy("Legal")])]
)

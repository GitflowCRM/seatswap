import Foundation
import SeatswapCore

// Writes a fake Seatswap demo tree: seatswap-demo-data <folder>
let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write(Data("Usage: seatswap-demo-data <folder>\n".utf8))
    exit(2)
}
do {
    try Demo.generate(into: URL(fileURLWithPath: args[1], isDirectory: true))
    print("Demo data written to \(args[1]). Start it with: open build/Seatswap.app --args --demo \(args[1])")
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}

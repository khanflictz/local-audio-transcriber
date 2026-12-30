import Darwin
import Foundation
import SwiftUI

umask(0o077)
var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--data" {
    guard args.count > 1 else {
        errLine("--data needs a folder")
        exit(2)
    }
    Options.data = URL(fileURLWithPath: args[1], isDirectory: true)
    args.removeFirst(2)
}
// An unknown word is an error, not a reason to open the window. Finder may pass its own options, which start with a dash.
if let first = args.first, !first.hasPrefix("-") || ["--help", "-h"].contains(first) {
    do { exit(try runCLI(args)) } catch {
        errLine(error.localizedDescription)
        exit(1)
    }
}
AudioApp.main()

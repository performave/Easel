import SwiftUI

/// One program, two jobs: the app, or the small go-between an AI app starts to talk to it.
@main enum Entry {
    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--mcp") { Bridge.run(key: CommandLine.arguments.indices.contains(i + 1) ? CommandLine.arguments[i + 1] : "") }
        EaselApp.main()
    }
}

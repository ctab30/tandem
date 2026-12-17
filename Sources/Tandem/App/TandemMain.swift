import Darwin
import Foundation

@main
struct TandemMain {
    static func main() {
        if CommandLine.arguments.contains("--mcp") {
            TandemMCPServer.runStdio()
            exit(0)
        }
        TandemApp.main()
    }
}

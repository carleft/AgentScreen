import Foundation

@main
enum EntryPoint {
    static func main() {
        if CommandLine.arguments.contains("--mcp") {
            MCPBridge.run()
        } else {
            AgentScreenApp.main()
        }
    }
}

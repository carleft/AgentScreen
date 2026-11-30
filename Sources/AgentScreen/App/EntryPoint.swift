import Foundation

@main
enum EntryPoint {
    static func main() {
        if CommandLine.arguments.contains("--service") {
            AgentScreenService.run()
        } else if CommandLine.arguments.contains("--cli") {
            AgentScreenCLI.run(arguments: Array(CommandLine.arguments.dropFirst().filter { $0 != "--cli" }))
        } else if CommandLine.arguments.count > 1 || URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == "agent-screen" {
            AgentScreenCLI.run(arguments: Array(CommandLine.arguments.dropFirst()))
        } else {
            AgentScreenApp.main()
        }
    }
}

import AdaptiveRuntime
import Foundation

@main
struct Demo {
    static func main() async throws {
        let options = Set(CommandLine.arguments.dropFirst())
        let allowed: Set<String> = ["--cloud-allowed", "--invalid-local", "--force-cloud", "--force-local", "--offline", "--timeout"]
        guard options.isSubset(of: allowed) else {
            print("Usage: adaptive-demo [--cloud-allowed] [--invalid-local] [--force-cloud|--force-local] [--offline] [--timeout]")
            return
        }
        let runtime = DemoFixtures.runtime(invalidLocal: options.contains("--invalid-local"),
                                          environment: .init(networkAvailable: !options.contains("--offline")))
        let result = await runtime.run(AIRequest(input: DemoFixtures.input,
            privacy: options.contains("--cloud-allowed") ? .cloudAllowed : .localOnly,
            mode: options.contains("--force-cloud") ? .forceCloud : options.contains("--force-local") ? .forceLocal : .auto,
            deadlineMilliseconds: options.contains("--timeout") ? 30 : 30_000))
        // Only metadata is exported by default. Fixed fixture output is available in the iOS Demo.
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(result.trace), as: UTF8.self))
    }
}

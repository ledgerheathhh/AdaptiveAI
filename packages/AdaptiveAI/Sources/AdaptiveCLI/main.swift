import AdaptiveRuntime
import Foundation

@main
struct Demo {
    static func main() async throws {
        let options = Set(CommandLine.arguments.dropFirst())
        var allowed: Set<String> = ["--cloud-allowed", "--invalid-local", "--force-cloud", "--force-local", "--offline", "--timeout"]
        var router: (any DecisionRouter)?
        #if os(macOS)
        allowed.insert("--laya")
        if options.contains("--laya") { router = MacLayaRouter() }
        #endif
        guard options.isSubset(of: allowed) else {
            print("Usage: adaptive-demo [--cloud-allowed] [--invalid-local] [--force-cloud|--force-local] [--offline] [--timeout] [--laya (macOS)]")
            return
        }
        let runtime = DemoFixtures.runtime(invalidLocal: options.contains("--invalid-local"),
                                          environment: .init(networkAvailable: !options.contains("--offline")), router: router)
        let result = await runtime.run(AIRequest(input: DemoFixtures.input,
            privacy: options.contains("--cloud-allowed") ? .cloudAllowed : .localOnly,
            mode: options.contains("--force-cloud") ? .forceCloud : options.contains("--force-local") ? .forceLocal : .auto,
            deadlineMilliseconds: options.contains("--timeout") ? 30 : 30_000))
        // Only metadata is exported by default. Fixed fixture output is available in the iOS Demo.
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(result.trace), as: UTF8.self))
        // A terminal timeout can precede the child exiting. Keep its owner alive for cleanup.
        while await runtime.isStopping { try await Task.sleep(for: .milliseconds(10)) }
    }
}

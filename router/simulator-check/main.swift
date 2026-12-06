import Foundation
import AdaptiveRuntime

struct Reference: Decodable {
    let text: String
    let ids: [Int]
    let scores: [Double]?
}

let probe = try SimulatorProbe(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
let references = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
var predicted = 0, rejected = 0, mismatches = 0, flips = 0
var maxDelta = 0.0
for (index, reference) in references.enumerated() {
    do {
        let ids = try probe.tokens(reference.text)
        guard let expected = reference.scores, ids == reference.ids else {
            print("Token mismatch at row", index)
            mismatches += 1
            continue
        }
        let scores = try probe.scores(ids)
        maxDelta = max(maxDelta, abs(scores[0] - expected[0]), abs(scores[1] - expected[1]))
        if (scores[0] >= scores[1]) != (expected[0] >= expected[1]) { flips += 1 }
        predicted += 1
    } catch DecisionRouterError.inputTooLong where reference.scores == nil {
        rejected += 1
    }
}
print("Predicted", predicted, "over capacity", rejected, "token mismatches", mismatches, "choice changes", flips, "max score difference", maxDelta)
if mismatches > 0 || flips > 0 { exit(1) }

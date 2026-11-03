import AdaptiveRuntime
import AdaptiveVerification
import Foundation
import Testing

private struct ContractCase: Decodable {
    let id: String
    let input: String
    let valid: Bool
}

private var repository: URL {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

@Test func sharedContractCases() throws {
    let data = try Data(contentsOf: repository.appendingPathComponent("contracts/extraction-cases.json"))
    let cases = try JSONDecoder().decode([ContractCase].self, from: data)
    let objects = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    for (testCase, object) in zip(cases, objects) {
        let output = try JSONSerialization.data(withJSONObject: #require(object["output"]))
        let json = String(decoding: output, as: UTF8.self)
        var valid = true
        do { _ = try ExtractionVerifier.verify(json: json, input: testCase.input) } catch { valid = false }
        #expect(valid == testCase.valid, "Contract: \(testCase.id)")
    }
}

@Test func seedDraftsDecodeInSwift() throws {
    struct Sample: Decodable { let input: String; let gold: Extraction }
    let text = try String(contentsOf: repository.appendingPathComponent("eval/datasets/seed-20.jsonl"), encoding: .utf8)
    let lines = text.split(separator: "\n")
    #expect(lines.count == 20)
    for line in lines {
        let sample = try JSONDecoder().decode(Sample.self, from: Data(line.utf8))
        let json = String(decoding: try JSONEncoder().encode(sample.gold), as: UTF8.self)
        #expect(try ExtractionVerifier.verify(json: json, input: sample.input) == sample.gold)
    }
}

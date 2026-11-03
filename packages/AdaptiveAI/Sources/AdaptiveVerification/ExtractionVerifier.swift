import AdaptiveCore
import Foundation

public enum ExtractionVerifier {
    public static func verify(json: String, input: String) throws -> Extraction {
        guard json.utf8.count <= 262_144 else { throw VerificationError.outputTooLarge }
        let value = try JSONDecoder().decode(Extraction.self, from: Data(json.utf8))
        guard value.items.count <= 100 else { throw VerificationError.tooManyItems }
        for item in value.items {
            guard !item.action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  input.contains(item.evidence) else { throw VerificationError.invalidEvidence }
            for field in [item.owner, item.dueText].compactMap({ $0 }) {
                guard !field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      item.evidence.contains(field) else { throw VerificationError.ungroundedField }
            }
        }
        return value
    }
}
public enum VerificationError: Error { case outputTooLarge, tooManyItems, invalidEvidence, ungroundedField }

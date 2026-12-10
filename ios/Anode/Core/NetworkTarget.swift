import Foundation

enum NetworkTarget {
    static func domain(_ input: String) -> String? {
        let host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.count > 1, !labels.last!.allSatisfy(\.isNumber),
              labels.allSatisfy({
                  (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-"
                      && $0.range(of: #"^[a-z0-9-]+$"#, options: .regularExpression) != nil
              }) else { return nil }
        return host
    }
}

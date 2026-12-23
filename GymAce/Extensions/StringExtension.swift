import Foundation

extension String {
    var isBlankOrEmpty: Bool {
        return self.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

extension Sequence where Element == AttributedString {
    func joined(separator: AttributedString = AttributedString()) -> AttributedString {
        var isFirst = true
        return reduce(into: AttributedString()) { result, element in
            if isFirst {
                isFirst = false
            } else {
                result.append(separator)
            }
            result.append(element)
        }
    }

    func joined(separator: String) -> AttributedString {
        joined(separator: AttributedString(separator))
    }
}

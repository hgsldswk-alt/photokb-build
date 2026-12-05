import Foundation

struct TaskRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let date: Date
    let recipe: Recipe
    var measuredBytes: Int
    var photos: ResultGroup?
    var pdfBytes: Int?
    var pdfPages: Int?
    var retained = false
    var hasCopy = false

    var isPDF: Bool { recipe.pdf != nil }

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query) ||
            date.formatted(date: .abbreviated, time: .omitted).localizedStandardContains(query) ||
            date.ISO8601Format().contains(query)
    }
}

enum BatchQueue {
    static let basicCapacity = 10
    static let paidCapacity = 50

    static func capacity(hasPaidAccess: Bool) -> Int { hasPaidAccess ? paidCapacity : basicCapacity }

    static func filter(_ inputs: [PhotoInput], minimumBytes: Int?) -> [PhotoInput] {
        guard let minimumBytes else { return inputs }
        return inputs.filter { ($0.bytes ?? 0) >= minimumBytes }
    }
}

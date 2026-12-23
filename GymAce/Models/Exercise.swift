import Foundation

enum BaseWeight: Codable {
    /// The exercise has no weight associated with it.
    case none
    
    /// The exercise uses the base weight from an "other" exercise. The other exercise is found using this
    /// exercise's formal name.
    case other
    
    /// The exercise does have a weight. Typically this will be mapped onto an actual weight using a weight set.
    case weight(Float)
}

extension BaseWeight {
    func dump(_ model: Model, _ program: Program, _ exercise: Exercise) -> String {
        var result: String
        switch self {
            case .none:
                result = "none\n"
            case .other:
            if let (other, _) = exercise.findOtherExercise(program) {
                result = "other (\(other.name))\n"
            } else {
                result = "other (missing)\n"
            }
            case .weight(let w):
                if let wn = exercise.weightSet, let ws = model.weightSets[wn] {
                    result = ws.closest(target: w).text() + "\n"
                } else {
                    result = formatWeight(w, .None) + " (missing weight set)\n"
                }
        }
        return result
    }
}

/// How to perform an exercise. These are added to workouts using ExerciseEntry.
@Observable
final class Exercise: Codable {
    /// The name shown in the workout view.
    var name: String

    /// Official name, used to lookup notes for an exercise.
    var formalName: String

    /// How to perform the exercise.
    var styleName: String
    
    /// Optional set of weights to use with the exercise.
    var weightSet: String?

    /// The weight to use for an exercise before percentage modifiers are applied.
    var baseWeight: BaseWeight
    
    /// Set if the exercise is part of a family of related exercises.
    var group: String? = nil

    /// Shown in the workout view if the entry is disabled. If the exercise is part of a group then this is shown if
    /// all the exercises in the group are disabled.
    var enableIf: String? = nil
    
    /// Record of when and what the user did for a workout. Last is the most recent.
    var history: [Completed] = []
        
    init (name: String, formalName: String, styleName: String, weights: String? = nil, weight: BaseWeight = .none, group: String? = nil) {
        self.name = name
        self.formalName = formalName
        self.styleName = styleName
        self.weightSet = weights
        self.baseWeight = weight
    }
        
    func fixup() {
//        if name == "Chin Ups" {
//            if var c = history.last {
//                c.weight = 0.0
//            }
//        }
    }
        
    func findIssues(_ model: Model, _ program: Program) -> String? {
        var issues = ""
        
        if !self.formalName.isBlankOrEmpty && !model.notes.has(self.formalName) {
            if let p = model.active(), p.name == program.name { // we only add weight sets for the active program
                issues += "There's no note for '\(self.formalName)'. "
            }
        }

        if let wn = self.weightSet, !wn.isBlankOrEmpty {
            if model.weightSets[wn] == nil {
                issues += "There is no weight set named '\(wn)'. "
            }
        }
        if case .other = self.baseWeight {
            if self.findOtherExercise(program) == nil {
                issues += "Couldn't find a base exercise named '\(self.formalName)'. "
            }
        }
        
        issues += findStyleIssues(program)

        return issues.isEmpty ? nil : issues
    }

    func clone() throws -> Self {
        let encoder = JSONEncoder()
        let data = try encoder.encode(self)
        let decoder = JSONDecoder()
        return try decoder.decode(Self.self, from: data)
    }

    func dump(_ model: Model, _ program: Program) -> String {   // TODO include history?
        var result = ""
        let style = program.findStyle(styleName)
        if case .missing = style {
        } else {
            result += style.dump(includeType: false, prefix: "      ") // redundant but makes result look a lot better
        }
        result += "      base weight: " + baseWeight.dump(model, program, self)
        result += "      formal name: \(formalName)\n"
        result += "      style: \(styleName)\n"
        if let ws = weightSet {
            result += "      weight set: \(ws)\n"
        }
        return result
    }

    func latestCompleted() -> Completed? {
        return history.last
    }
}

func joinLabelArray(_ labels: [String]) -> [String] {
    var parts: [(Int, String)] = []
    
    for label in labels {
        if let last = parts.last, last.1 == label {
            parts[parts.count-1].0 += 1
        } else {
            parts.append((1, label))
        }
    }
    
    return parts.map {
        if $0.0 == 1 {
            $0.1
        } else {
//            if let c = $0.1.last, c.isNumber {
//                "\($0.1)x\($0.0)"
//            } else {
                "\($0.1) x\($0.0)"
//            }
        }
    }
}

/// Takes arrays like ["10s", "10s", "30s"] and converts them into "10s x2, 30s"
func joinLabels(_ labels: [String]) -> String {
    joinLabelArray(labels).joined(separator: ", ")
}

/// Takes arrays like [10, 10, 5] and converts them into "2x10, 5"
func joinReps(_ labels: [String]) -> String {
    var parts: [(Int, String)] = []
    
    for label in labels {
        if let last = parts.last, last.1 == label {
            parts[parts.count-1].0 += 1
        } else {
            parts.append((1, label))
        }
    }
    
    return parts.map {
        if $0.0 == 1 {
            $0.1
        } else {
            "\($0.0)x\($0.1)"
        }
    }.joined(separator: ", ")
}

// TODO these names are kind of terrible
// sould they be named after usage? or take a pattern? or enum?
func secsToMinStr(_ secs: Int) -> String {
    if secs > 60*60 {
        let h = Int(Float(secs)/(60.0*60.0))
        let m = (secs - 60*60*h)/60
        if m > 0 {
            return String(format: "%dh %dm", h, m)
        } else if h == 1 {
            return "1 hour"
        } else {
            return String(format: "%d hours", h)
        }
    } else if secs > 60 {
        let n = Float(secs)/60.0
        return String(format: "%.1f mins", n)
    } else if secs == 1 {
        return "1 sec"
    } else {
        return "\(secs) secs"
    }
}

func secsToLongStr(_ secs: Int) -> String {
    if secs > 60*60 {
        let n = Float(secs)/(60.0*60.0)
        return String(format: "%.1f hours", n)
    } else if secs > 60 {
        let n = Float(secs)/60.0
        return String(format: "%.1f mins", n)
    } else if secs == 1 {
        return "1 sec"
    } else {
        return "\(secs) secs"
    }
}

func secsToShortStr(_ secs: Int) -> String {
    if secs > 60*60 {
        let n = Float(secs)/(60.0*60.0)
        return String(format: "%.1fh", n)
    } else if secs > 60 {
        let n = Float(secs)/60.0
        return String(format: "%.1fm", n)
    } else {
        return "\(secs)s"
    }
}

/// Parses strings formatted as 30, 30s, 3.1m, or 10h and returns seconds.
func parseShortSecs(_ str: String) -> Int? {
    var result: Int? = nil
    if str.last == "h" {
        let s = str.dropLast(1)
        if let n = Float(s) {
            result = Int(60.0*60.0*n)
        }
    } else if str.last == "m" {
        let s = str.dropLast(1)
        if let n = Float(s) {
            result = Int(60.0*n)
        }
    } else if str.last == "s" {
        let s = str.dropLast(1)
        if let n = Float(s) {
            result = Int(n)
        }
    } else {
        if let n = Float(str) {
            result = Int(n)
        }
    }
    return result
}

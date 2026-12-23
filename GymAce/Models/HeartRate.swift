import Foundation
import SwiftUI

@Observable
final class HeartRate {
    private var isEnabled = false
    private var heartRates: [String] = []
    private var lastSecs: Int? = nil
    
    static let heartRate = HeartRate()

    func canEnable() -> Bool {
        return healthKit.enabled && healthKit.inProgress
    }

    var enabled: Bool {
        get {isEnabled}
        set {
            if newValue {
                assert(canEnable())
                isEnabled = true
                heartRates = []
                lastSecs = nil
                healthKit.resetHeartRate()
            } else {
                isEnabled = false
            }
        }
    }

    /// Returns heart rates as color coded strings based on age-adjusted heart rate zones,
    /// e.g. "96 x4 120 x2 bpm".
    func getHeartRate() -> AttributedString? {
//        assert(isEnabled)                                     // can't quite do this because we are called within an async closure
        let currentSecs = Int(Date().timeIntervalSince1970)
        if currentSecs != lastSecs {
            if abs(currentSecs) % 5 == 0 || lastSecs == nil {   // fetch often so we should always have a sample
                healthKit.fetchHeartRate()
            }
            if abs(currentSecs) % 10 == 0 {                     // sample less because it's beats per minute...
                if let hr = healthKit.popHeartRate() {
                    if let zone = getZone(hr) {
                        heartRates.append("\(Int(hr))z\(zone)") // mapRate will color code bazed on the zone index
                    } else {
                        heartRates.append("\(Int(hr))")
                    }
                }
            }
            lastSecs = currentSecs
        }
        if !heartRates.isEmpty {
            let maxSamples = 6
            var slabels = joinLabelArray(heartRates)
            if slabels.count > maxSamples {
                slabels = Array(slabels.dropFirst(slabels.count - maxSamples))
            }
            let alabels = slabels.map {mapRate($0)}
            return alabels.joined(separator: ", ") + AttributedString(" bpm")
        }
        return nil
    }

    // 1 through 5, see https://www.puregym.com/blog/exercise-heart-rate-zones-explained/
    private func getZone(_ hr: Double) -> Int? {
        guard let age = healthKit.age() else {return nil}
        let max = Double(220 - age)
        let percent = 100.0 * hr / max
        if percent < 60 {
            return 1
        } else if percent < 70 {
            return 2
        } else if percent < 80 {
            return 3
        } else if percent < 90 {
            return 4
        } else {
            return 5
        }
    }

    private func mapRate(_ r: String) -> AttributedString {
        if let i = r.firstIndex(of: "z") {
            let j = r.index(after: i)
            let k = r.index(after: j)
            var a = AttributedString(r.replacingCharacters(in: i..<k, with: ""))
            if r.contains("z1") {
                a.foregroundColor = .black  // Very easy, can chat freely
            } else if r.contains("z2") {
                a.foregroundColor = .green  // Easy, full sentences
            } else if r.contains("z3") {
                a.foregroundColor = .yellow // Moderate, short sentences
            } else if r.contains("z4") {
                a.foregroundColor = .orange // Hard, a few words at a time
            } else  {
                a.foregroundColor = .red    // Maximum, cannot talk
            }
            return a
        } else {
            return AttributedString(r)
        }
    }
}

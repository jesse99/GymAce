import Foundation
import HealthKit

let healthKit: HealthKit = HealthKit()

@Observable
class WorkoutStatus {
    private let workout: String?
    private var message: String?
    private let date: Date
    
    init(_ message: String) {
        self.workout = nil
        self.message = message
        self.date = Date()
    }

    init(_ workout: String, _ message: String) {
        self.workout = workout
        self.message = message
        self.date = Date()
    }
    
    func text(_ workout: String) -> String? {
        let secs = Date().timeIntervalSince(date)
        if secs > 60 {
            self.message = nil   // so SwiftUI picks up on the change, TODO even with this the message isn't timing out
        }
        if let w = self.workout {
            return w == workout ? self.message : nil
        } else {
            return self.message
        }
    }
}

@Observable
final class HealthKit: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    private(set) var enabled = false
    private(set) var inProgress: Bool = false
    private(set) var status: WorkoutStatus? = nil

    private(set) var heartRate: Double? = nil   // bpm
    private(set) var distance: Double? = nil    // meters

    private var workout: String? = nil
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    
    func requestPerms() {
        guard let hr = HKObjectType.quantityType(forIdentifier: .heartRate)
        else {
            return
        }
        guard let d = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning)
        else {
            return
        }

        let read: Set = [hr, d, HKObjectType.workoutType(), HKCharacteristicType(.dateOfBirth)]
        let write: Set = [HKObjectType.workoutType()]
        store.requestAuthorization(toShare: write, read: read) {success, error in
            if let error {
                print("HealthKit auth error:", error.localizedDescription)
                self.enabled = false
            } else {
                self.enabled = success
                print(success ? "HealthKit access granted" : "HealthKit access denied")
            }
        }
    }

    func start(_ type: UInt) async {
        guard !inProgress && enabled else {
            return
        }
        guard let wt = HKWorkoutActivityType(rawValue: type) else {
            return
        }
        do {
            let config = HKWorkoutConfiguration()
            config.activityType = wt
            config.locationType = .indoor 
            
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            session.delegate = self
            
            let builder = session.associatedWorkoutBuilder()
            builder.delegate = self
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            
            session.prepare()
            
            let now = Date()
            session.startActivity(with: now)
            try await builder.beginCollection(at: now)
            
            inProgress = true
            workout = nil
            self.session = session  // the fields are optional so it's easier to use local variables above
            self.builder = builder
            print("Workout started successfully")
        } catch {
            status = WorkoutStatus("Failed connecting to HealthKit: \(error.localizedDescription).")
        }
    }

    // TODO stop this (for walk type exercises at least) after a few mins of no activity
    // should be able to use a DispatchQueue instead of a timer, see https://stackoverflow.com/questions/70993093/swiftui-5-5-timeout-after-x-of-inactivity
    // might want to record a timestamp of last distance set
    // probably also need to ask the user whether to stop
    func stop(_ workout: String) {
        guard inProgress && enabled else {
            return
        }
        guard let session = session else {return}
        session.stopActivity(with: Date())
        inProgress = false
        self.workout = workout
        print("Ending workout...")
    }

    func resetHeartRate() {
        heartRate = nil
    }

    func fetchHeartRate() {
        Task {
            if let sample = try? await fetchMostRecentSample(for: .heartRate) {
                let value = sample.quantity
                    .doubleValue(for: HKUnit.count().unitDivided(by: HKUnit.minute()))
                heartRate = value
            }
        }
    }
    
    func age() -> Int? {
        do {
            let calendar = Calendar.current
            let birthday = try store.dateOfBirthComponents()
            guard let birthDate = calendar.date(from: birthday) else {
                return nil
            }
            
            let now = Date()
            let components = calendar.dateComponents([.year], from: birthDate, to: now)
            return components.year
        } catch {
            return nil
        }
    }

    func popHeartRate() -> Double? {
        defer {self.heartRate = nil}
        return self.heartRate
    }

    private func fetchMostRecentSample(for identifier: HKQuantityTypeIdentifier) async throws -> HKQuantitySample? {
        // Get the quantity type for the identifier
        guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else {
            return nil
        }

        // Query for samples from start of today until now, sorted by end date descending
        let predicate = HKQuery.predicateForSamples(
            withStart: Calendar.current.startOfDay(for: Date()),
            end: Date(),
            options: .strictStartDate
        )
        let sortDescriptor = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: false
        )

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: quantityType,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    if let sample = samples?.first {
                        continuation.resume(returning: sample as? HKQuantitySample)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            store.execute(query)
        }
    }
    
    // HKLiveWorkoutBuilderDelegate callback
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
    }
    
    // HKLiveWorkoutBuilderDelegate callback
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        for sampleType in collectedTypes {
            guard let quantityType = sampleType as? HKQuantityType else {continue}
            
            let statistics = workoutBuilder.statistics(for: quantityType)
            if let stats = statistics {
                updateMetrics(for: stats)
            }
        }
    }

    // Note that this didn't work for heart rate (neither did the apple sample code that used this method).
    private func updateMetrics(for statistics: HKStatistics) {
        switch statistics.quantityType {
        case HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning):
            if let value = statistics.sumQuantity()?.doubleValue(for: HKUnit.meter()) { // there's no feet option
                self.distance = value
            }
        default:
            break
        }
    }

    private func distanceQuantityType(for activityType: HKWorkoutActivityType) -> HKQuantityType? {
        switch activityType {
        case .walking, .running:
            return HKQuantityType(.distanceWalkingRunning)
        case .rowing:
            return HKQuantityType(.distanceRowing)
        case .cycling:
            return HKQuantityType(.distanceCycling)
        default:
            return nil
        }
    }

    // HKWorkoutSessionDelegate callback
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        if toState == .stopped, let builder = self.builder {
            Task {
                do {
                    try await builder.endCollection(at: date)
                    
                    var mesg: String
                    if let start = builder.startDate, date.timeIntervalSince(start) <= 2*60 {
                        builder.discardWorkout()
                        mesg = "Discarded workout because it was too short."
                    } else {
                        _ = try await builder.finishWorkout()
                        mesg = "Saved workout to HealthKit."
                    }
                    workoutSession.end()
                    
                    await MainActor.run {
                        if let w = workout {
                            status = WorkoutStatus(w, mesg)
                        } else {
                            status = WorkoutStatus(mesg)
                        }
                    }
                } catch {
                    status = WorkoutStatus("Failed saving workout to HealthKit: \(error.localizedDescription).")
                }
            }
        }
    }
    
    // HKWorkoutSessionDelegate callback
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        print("Workout session failed: \(error.localizedDescription)")
    }
}

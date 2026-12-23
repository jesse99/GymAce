import AudioToolbox
import Foundation
import StoreKit // Required for requestReview
import SwiftUI

fileprivate var heartRates: [String] = []
fileprivate var lastSecs = -1

// 1 through 5, see https://www.puregym.com/blog/exercise-heart-rate-zones-explained/
func getZone(_ hr: Double) -> Int? {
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

func mapRate(_ r: String) -> AttributedString {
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

func getHeartRate(_ secs: Int) -> AttributedString? {
    if healthKit.enabled && healthKit.inProgress {
        if secs != lastSecs {
            if abs(secs) % 5 == 0 || lastSecs < 0 {  // fetch often so we should always have a sample
                healthKit.fetchHeartRate()
            }
            if abs(secs) % 10 == 0 {                // sample less because it's beats per minute...
                if let hr = healthKit.popHeartRate() {
                    if let zone = getZone(hr) {
                        heartRates.append("\(Int(hr))z\(zone)")
                    } else {
                        heartRates.append("\(Int(hr))")
                    }
                }
            }
            lastSecs = secs
        }
        if !heartRates.isEmpty {
            let slabels = joinLabelArray(heartRates)
            let alabels = slabels.map {mapRate($0)}
            return alabels.joined(separator: ", ") + AttributedString(" bpm")
        }
    }
    return nil
}

@ViewBuilder
func createRestingTimerView(_ remaining: Int) -> some View {
    let title: String = if remaining > 0 {  // was getting compiler errors trying to destructure a tuple of (title, color)
        secsToLongStr(remaining)
    } else if remaining > -5 {
        "Done"
    } else {
        secsToLongStr(-remaining) + " over"
    }
    let color: Color = if remaining > 0 {
        .red
    } else if remaining > -5 {
        .green
    } else {
        .green
    }

    Text(title)
        .font(.largeTitle)
        .foregroundColor(color)
}

struct ExerciseView: View { // TODO can use @Environment(\.dynamicTypeSize) to scale font sizes
    var model: Model        // see https://www.swiftyplace.com/blog/swiftui-font-and-texts
    var program: Program
    var workout: Workout
    var exercise: Exercise
    @Bindable var entry: ExerciseEntry
    @State var showHeartRate = false
    @State var confirmClear = false
    @State var progressed = 0
    @State var advance = false
    @Environment(\.dismiss) var dismiss
    @Environment(\.requestReview) var requestReview
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack {
            // Warmup 3 of 3
            let plan = ExercisePlan(model, program, workout, exercise)
            Text(entry.headline(plan))
                .font(.headline)
                .padding(2)
            
            // 5 reps @ 225 lbs
            Text(entry.subhead(plan, model, program, workout, exercise))
                .font(Font.body)
                .foregroundColor(subheadColor())
            
            // 45x2
            if let s = entry.footer(plan) {
                Text(s)
                    .font(.body)
                    .padding(.bottom, 2)
            }
            
            // 90% of 250 lbs
            if let s = entry.subfooter(plan, model, program, exercise) {
                Text(s)
                    .font(Font.footnote)
                    .padding(2)
            }
            
            if let t = workout.type, t == 24 || t == 37 || t == 46 || t == 52 { // hiking, running, swimming, or walking
                if let value = healthKit.distance {
                    let s = if case .Metric = model.defaultUnits() {
                        String(format: "%.3f km", value/1000)
                    } else {
                        String(format: "%.2f  miles", value*0.000621371)
                    }
                    Text("distance: \(s)")
                        .font(.body)
                        .padding(.top, 10)
                }
            }
            if showHeartRate {
                TimelineView(.periodic(from: .now, by: 1.0)) {context in
                    if let hr = getHeartRate(Int(context.date.timeIntervalSince1970)) {
                        Text(hr)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .font(.body)
                            .padding(.top, 10)
                    } else {
                        Text("sampling heart rate")
                            .font(.body)
                            .padding(.top, 10)
                    }
                }
            }
            
            // The way this works is that the user does a set.
            // View will have a Next button (and optionally a picker for actual reps).
            // When that Next is pressed we will show a timer (if there is rest enabled).
            // When resting the button will change to "Stop Resting".
            // If Stop Resting is pressed (or Next with no rest) then the view changes to show the next set.
            // If there are no more sets then the button changes to "Finished".
            
            // Next/Finished button
            if case .finished = entry.mode {
                if canSetWeight() {             // user has done all sets
                    Stepper("Weight", onIncrement: advanceWeight, onDecrement: dropWeight)
                        .fixedSize()
                } else if let newExercise = canAdvance() {
                    Toggle("Advance to \(newExercise)", isOn: $advance)
                        .padding()
                }
                Button("Finished") {
                    entry.finishedExercise()
                    if advance {
                        doAdvance()
                    }
                    if healthKit.enabled && healthKit.inProgress && workout.allFinished(program) {
                        healthKit.stop(workout.name)
                    }
                    model.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 20)
            } else {
                if case .resting(let target) = entry.mode { // user has finished a set and is now resting
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let remaining = remainingSecs(now: context.date, target: target)
                        createRestingTimerView(remaining)
                    }
                    .padding(.top, 5)
                    Button(stopTitle()) {
                        entry.completedSet(plan)
                        if entry.isFinished(program, exercise) {
                            gotoFinished()
                        } else {
                            entry.mode = .performing
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 5)
                } else if case .manualTimer(let start, let oldMode) = entry.mode {   // user has explicitly started a timer
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let remaining = elapsedSecs(now: context.date, start: start)
                        Text(secsToLongStr(remaining))
                            .font(.largeTitle)
                            .foregroundColor(.red)
                    }
                    .padding(.top, 5)
                    Button("Stop Timer") {
                        if oldMode == 2 {
                            entry.mode = .finished
                        } else {
                            entry.mode = .performing
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 5)
                } else {
                    if entry.canSetActualReps(plan) {    // user is in the middle of a set
                        Picker("", selection: expectedBinding(plan)) {
                            ForEach(0...entry.maxEpectedHint(plan), id: \.self) {n in
                                Text("\(n) reps").tag(n)
                            }
                        }
                        .labelsHidden()
                    }
                    if case .timing = entry.mode, let working = entry.working {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            let elapsed = Int(context.date.timeIntervalSince(working.started))
                            Text(secsToLongStr(elapsed))
                                .font(.largeTitle)
                                .foregroundColor(.green)
                        }
                        .padding(.top, 5)
                    }
                    Button(nextTitle()) {
                        if let rest = entry.rest(plan) {
                            entry.mode = .resting(Date().addingTimeInterval(TimeInterval(rest)))
                        } else if case .timed = program.findStyle(exercise.styleName) {
                            if case .timing = entry.mode {
                                gotoFinished()
                            } else {
                                entry.mode = .timing
                            }
                        } else {
                            entry.completedSet(plan)
                            
                            // Note that we don't go to picking here because if there's no rest
                            // we always show the picker.
                            if entry.isFinished(program, exercise) {
                                gotoFinished()
                            } else {
                                entry.mode = .performing
                            }
                        }
                        recordWorkout()
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 20)
                }
            }
            //            if case .oneRepMax = exercise.data, !entry.isFinished(program, exercise) {
            //                Text("Set the exercise weight to 90% or so of your one rep max. After finishing, the weight will be updated to reflect your actual one rep max.")
            //                    .font(.footnote)
            //                    .padding(.top, 10)
            //            }
            if let s = findNotes(plan) {
                Text(s)
                    .font(.footnote)
                    .padding(.top, 10)
            }
            if let s = exercise.findIssues(model, program) {
                Text(s)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, 10)
            }
        }
        .navigationTitle(entry.name)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("Clear History", action: {confirmClear = true})
                        .disabled(exercise.history.isEmpty)
                    NavigationLink(destination: EditExercise(model: model, program: program, exercise: program.findExercise(entry.name)!)) {
                        Text("Edit Exercise")
                    }
                    NavigationLink(destination: editNote(model, exercise.formalName)) {
                        Text("Edit Note")
                    }
                    Button("Reset Exercise", action: resetExercise)
                    if case .performing = entry.mode {
                        Button("Start Timer") {startTimer(0)}
                    } else if case .finished = entry.mode {
                        Button("Start Timer") {startTimer(2)}
                    }
                } label: {
                    Image(systemName: "line.horizontal.3")
                        .foregroundColor(blueColor(colorScheme))
                }
            }
            if healthKit.enabled {
                ToolbarItem {
                    Button {
                        showHeartRate.toggle()
                        if showHeartRate {
                            heartRates = []
                            lastSecs = -1
                            healthKit.resetHeartRate()
                        }
                    } label: {
                        Image(systemName: showHeartRate ? "bolt.heart.fill" : "heart.fill")
                            .foregroundStyle(healthKit.enabled && healthKit.inProgress ? .red : Color(UIColor.systemGray))
                    }
                }
            }
        }
        .padding(20)
        .onAppear {
            entry.started(model, program, workout, exercise)
        }
        TabView {
            // History tab
            List {
                if let w = entry.working, !w.values.isEmpty {
                    workingView(model, program, exercise, w)
                }
                ForEach((0..<exercise.history.count).reversed().suffix(20), id: \.self) {
                    completedView(model, program, exercise, $0, colorScheme)
                }
            }
            .listStyle(.plain)
            .tabItem {Label("History", systemImage: "figure.run")}
            .confirmationDialog(
                "Are you sure you want to delete all the history entries for this exercise?",
                isPresented: $confirmClear,
                titleVisibility: .visible,
            ) {
                Button("Delete", role: .destructive) {
                    withAnimation {
                        clearHistory()
                    }
                }
                Button("Cancel", role: .cancel) {}  // this isn't notmally shown now: users are expected to click outside the alert to cancel
            }
            
            // Note tab
            ScrollView {
                Text(LocalizedStringKey(model.notes.find(exercise.formalName))) // localized so that markdown works
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 10)
            }
            .tabItem {Label("Notes", systemImage: "book.pages")}
        }
    }
    
    private func clearHistory() {
        exercise.history.removeAll()
    }
    
    private func expectedBinding(_ plan: ExercisePlan) -> Binding<Int> {
        Binding(
            get: {return entry.expectedReps(plan)},
            set: {entry.setActualReps(plan, $0)}
        )
    }
    
    private func findNotes(_ plan: ExercisePlan) -> String? {
        var notes: String? = nil
        
        if case .durations(let d) = program.findStyle(exercise.styleName), let target = d.targetSecs {
            for set in plan.sets {
                if case .duration = set.expected, let r = set.rest, r < target {
                    notes = "Target is \(target) seconds."
                }
            }
        }
        
        return notes
    }
    
    private func canSetWeight() -> Bool {
        // If the style handles progress then we won't show the weight picker (if needed
        // user can change weight via Edit Exercise).
        if exercise.progress(program) != nil {
            return false
        }
        
        // If the exercise has weight and a valid weight set then show the weight picker.
        if case .weight = exercise.baseWeight, exercise.weightSet != nil, model.weightSets[exercise.weightSet!] != nil {
            return true
        }
        
        return false
    }
    
    private func advanceWeight() {
        if case .weight(let w) = exercise.baseWeight {
            if let wn = exercise.weightSet {
                if let ws = model.weightSets[wn] {
                    exercise.baseWeight = .weight(ws.advance(target: w).value())
                }
            }
        }
    }
    
    private func dropWeight() {
        if case .weight(let w) = exercise.baseWeight {
            if let wn = exercise.weightSet {
                if let ws = model.weightSets[wn] {
                    exercise.baseWeight = .weight(ws.lower(target: w - 0.001).value())
                }
            }
        }
    }
    
    // If the exercise is part of a group and the user can advance to the next exercise
    // in the group then return that exercise name.
    private func canAdvance() -> String? {
        if case .none = exercise.baseWeight, let gname = exercise.group, exercise.hitTarget(program) {
            if let group = program.groups[gname], let i = group.firstIndex(of: exercise.name), i + 1 < group.count {
                let ename = group[i + 1]
                if let entry = workout.entries.first(where: {$0.name == ename}), !entry.enabled {
                    return ename
                }
            }
        }
        return nil
    }
    
    private func doAdvance() {
        if let newName = canAdvance() {
            let oldName = exercise.name
            for entry in workout.entries {
                if entry.name == oldName {
                    entry.enabled = false
                }
                if entry.name == newName {
                    entry.enabled = true
                }
            }
        }
    }
    
    private func nextTitle() -> String {
        if case .durations = program.findStyle(exercise.styleName) {
            return "Start"
        }
        if case .timed = program.findStyle(exercise.styleName) {
            if case .timing = entry.mode {
                return "Stop"
            } else {
                return "Start"
            }
        }
        return "Next"
    }
    
    private func stopTitle() -> String {
        if case .durations = program.findStyle(exercise.styleName) {
            return "Stop"
        }
        if case .timed = program.findStyle(exercise.styleName) {
            return "Stop"
        }
        return "Stop Resting"
    }
    
    private func resetExercise() {
        entry.mode = .performing
        progressed = 0
        entry.reset(model, program, workout, exercise)
    }
    
    private func startTimer(_ oldMode: Int) {
        entry.mode = .manualTimer(Date(), oldMode)
    }
    
    private func remainingSecs(now: Date, target: Date) -> Int {
        let remaining = Int(target.timeIntervalSince(now))
        if remaining == 0 { // can't just drop logic into a view so we'll use a lame side effect
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)    // this version works in the background
        }
        return remaining
    }
    
    private func elapsedSecs(now: Date, start: Date) -> Int {
        return Int(now.timeIntervalSince(start))
    }
    
    private func recordWorkout() {
        if let wt = workout.type, healthKit.enabled && !workout.allFinished(program) && !healthKit.inProgress {
            Task {
                await healthKit.start(wt)
            }
        }
    }
    
    private func subheadColor() -> Color {
        if entry.isFinished(program, exercise) {
            if progressed > 0 {
                return .green
            } else if progressed < 0 {
                return .red
            }
        }
        return Color(UIColor.label)
    }
    
    private func gotoFinished() {
        // We want to do this before the user presses the Finished button so that the user can
        // edit the Completed he just did.
        let p1rm = entry.completedLast(model, program, workout, exercise)
        program.didExercise()
        entry.mode = .finished
        
        if let n = exercise.progress(program), n != 0 {
            progressed = n
            if n > 0 {
                for _ in 0..<n {
                    advanceWeight()
                }
            }
            else if n < 0 {
                for _ in 0..<(-n) {
                    dropWeight()
                }
            }
        } else if let p = p1rm {
            progressed = p          // special case for oneRepmax style
        }
        
        if let n = model.numCompleted, n > 15 {
            askForReviewIfNeeded()
        }
    }
    
    func askForReviewIfNeeded() {
        guard let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        
        guard currentVersion != model.lastVersionPromptedForReview else {return}
        
        Task {@MainActor in
            requestReview()
            model.lastVersionPromptedForReview = currentVersion
        }
    }
}

// View for a line in the history tab.
@ViewBuilder
private func workingView(_ model: Model, _ program: Program, _ exercise: Exercise,_ working: Working) -> some View {
    VStack {
        HStack {
            // in progress
            Image(systemName: "questionmark.square.dashed")
            
            // today
            Text(Date().daysStr(0))
            
            // sets completed so far
            let b = exercise.findBaseWeight(program)
            let c = Completed(values: working.values, type: working.type, weights: working.weights, baseWeight: b, units: working.units)
            Text(c.details())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// View for a line in the history tab.
@ViewBuilder
private func completedView(_ model: Model, _ program: Program, _ exercise: Exercise,_ index: Int, _ scheme: ColorScheme) -> some View {
    let current = exercise.history[index]
    VStack {
        HStack {
            // icon labeling how well the user did compared to prior workout
            if let prior = exercise.history.at(index - 1) {
                let better = current.better(prior)
                if better == 1 {
                    Image(systemName: "hand.thumbsup.fill")     // current is better
                        .foregroundColor(.green)
                } else if better == 0 {
                    Image(systemName: "staroflife.fill")        // current is same as prior
                } else {
                    Image(systemName: "hand.thumbsdown.fill")   // current is worse
                        .foregroundColor(.red)
                }
            } else {
                Image(systemName: "staroflife.fill")
            }
            
            // the date the workout happened
            if let days = Date().daysBetween(current.completed) {
                Text(Date().daysStr(days))
            } else {
                Text("?")
            }
            
            // details for the workout
            NavigationLink {
                EditCompleted(program: program, model: model, exercise: exercise, current: current, index: index)
            } label: {
                Text(current.details())
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .gridColumnAlignment(.leading)
            .foregroundColor(blueColor(scheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let n = current.note {
            Text(n)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#Preview {
    let model = previewModel()
    let program = model.programs[0]
    let workout = program.workouts[0]
    let entry = workout.entries[0]
    let exercise = program.findExercise(entry.name)!
    NavigationStack {
        ExerciseView(model: model, program: program, workout: workout, exercise: exercise, entry: entry)
    }
}

#Preview("second") {
    let model = previewModel()
    let program = model.programs[0]
    let workout = program.workouts[0]
    let entry = workout.entries[1]
    let exercise = program.findExercise(entry.name)!
    NavigationStack {
        ExerciseView(model: model, program: program, workout: workout, exercise: exercise, entry: entry)
    }
}

#Preview("third") {
    let model = previewModel()
    let program = model.programs[0]
    let workout = program.workouts[1]
    let entry = workout.entries[0]
    let exercise = program.findExercise(entry.name)!
    NavigationStack {
        ExerciseView(model: model, program: program, workout: workout, exercise: exercise, entry: entry)
    }
}




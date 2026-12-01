// MARK: - Unidirectional Application Store
//
// Single `@MainActor` `ObservableObject` coordinating all 5 pillars (`Workouts`, `Macros`, `Recipes`,
// `Cycle`, `Vault`). All personal data mutations persist synchronously via `DatabaseManager` and
// credentials live in `KeychainStore`; optional BYO-AI requests (`AIProviderService`) and iCloud
// sync (`CloudSyncService`) run asynchronously without any Velda LLC-hosted backend.

import Foundation
import SwiftUI

enum RecipeDropdownKind {
    case meal
    case dietary
}

enum RoastVerifyEvent {
    case logMeal(
        name: String,
        portion: MealPortionEaten,
        baseKcal: Int,
        scaledKcal: Int,
        scaledSugarG: Int,
        scaledSodiumMg: Int,
        scaledCholesterolMg: Int
    )
    case deleteTodayMeal(name: String)
    case removeWorkoutItem(name: String)
}

@MainActor
final class LedgerStore: ObservableObject {
    @Published var activePillar: Pillar = .workouts
    @Published var inkWriteEpoch: Int = 0
    @Published var cycleTrackingEnabled: Bool = true

    // Workouts
    @Published var todayDow: Int = DatabaseManager.weekdayIndex()
    @Published var todayDate: String = DatabaseManager.isoDate()
    @Published var selectedDate: String = DatabaseManager.isoDate()
    @Published var displayedMonthAnchor: Date = Date()
    @Published var weekSlots: [WeekDaySlot] = []
    @Published var monthSlots: [MonthDaySlot] = []
    @Published var routines: [RoutineSummary] = []
    @Published var workout: DayWorkout?
    @Published var editRoutineMode: Bool = false
    @Published var editingRoutineId: String? = nil
    @Published var showMonthlyCalendar: Bool = false
    @Published var showRoutineManager: Bool = false
    @Published var routineManagerStartInCreate: Bool = false
    @Published var showCustomExerciseStudio: Bool = false
    @Published var showInlineRoutinePicker: Bool = false
    @Published var openVideoIds: Set<String> = []
    @Published var openTrendIds: Set<String> = []
    @Published var expandedExerciseIds: Set<String> = []
    @Published var pickerQuery: String = ""
    @Published var pickerMuscleRegion: MuscleRegion = .all
    @Published var pickerMuscleSubGroup: MuscleSubGroup? = nil
    @Published var pickerResults: [Exercise] = []
    @Published var pickerOpen: Bool = false
    @Published var pickerTargetRoutineId: String? = nil
    @Published var customQuickMuscleGroup: MuscleSubGroup = .custom
    @Published var customLinkedVideoFilename: String = ""
    @Published var customExercises: [Exercise] = []

    // AI Routine Builder ("Create for Me")
    @Published var isGeneratingRoutine: Bool = false
    @Published var routineAIError: String? = nil

    // Weight Log
    @Published var showWeightLog: Bool = false
    @Published var weightLogs: [WeightLogEntry] = []

    // Diet & Macros
    @Published var macroDate: String = DatabaseManager.isoDate()
    @Published var macroTargets: MacroTargets = .default
    @Published var dailyMacros: DailyMacroTotals = DailyMacroTotals(
        kcal: 0,
        proteinG: 0,
        carbsG: 0,
        fatG: 0,
        sodiumMg: 0,
        sugarG: 0,
        cholesterolMg: 0,
        entries: []
    )
    @Published var recentKcalPoints: [DailyKcalPoint] = []
    @Published var savedMeals: [SavedMeal] = []
    @Published var isEstimatingMacros: Bool = false
    @Published var macroAIError: String? = nil

    // Cycle Tracking
    @Published var cycleSelectedDate: String = DatabaseManager.isoDate()
    @Published var cycleMonthAnchor: Date = Date()
    @Published var cycleLogs: [CycleLogEntry] = []
    @Published var cycleSummary: CycleSummary = CycleSummary(
        currentCycleDay: nil,
        estimatedPhase: "No Cycle Logged",
        avgCycleLength: 28,
        avgPeriodLength: 5,
        nextPredictedStart: nil,
        daysUntilNextPeriod: nil,
        predictedPeriodDates: [],
        periods: []
    )

    // Recipes
    @Published var recipeTab: RecipeTab = .saved
    @Published var mealFilter: MealFilter = .all
    @Published var dietaryFilters: [String] = []
    @Published var openDropdown: RecipeDropdownKind? = nil
    @Published var expandedRecipeId: String? = nil
    @Published var savedRecipes: [Recipe] = []
    @Published var discoverRecipes: [Recipe] = []
    @Published var discoverQuery: String = ""
    @Published var isDiscovering: Bool = false
    @Published var discoverError: String? = nil
    @Published var generatingImageRecipeId: String? = nil
    @Published var isImportingRecipeAI: Bool = false

    // AI Providers & Verification
    @Published var activeAIProvider: AIProvider = .gemini
    @Published var providerStates: [AIProvider: AIProviderConfigState] = [:]
    @Published var providerEffortLevels: [AIProvider: AIEffortLevel] = [:]
    @Published var aiRunLogs: [AIRunLogEntry] = []
    @Published var isTestingAI: Bool = false
    @Published var isSigningInOpenAI: Bool = false
    @Published var lastPingResult: AIPingResult? = nil

    // Vault & Toast
    @Published var storage: StorageMetrics?
    @Published var toastMessage: String? = nil

    // Roast Commentary (WTF-Forecast Style)
    @Published var roastModeEnabled: Bool = false
    @Published var roastAudience: RoastAudience = .unisex
    @Published var roastNotificationsEnabled: Bool = false
    @Published var activeRoastBanner: ActiveRoastBanner? = nil

    var selectedDow: Int {
        DatabaseManager.weekdayIndex(DatabaseManager.dateFromISO(selectedDate))
    }

    var visiblePillars: [Pillar] {
        cycleTrackingEnabled
            ? [.workouts, .macros, .recipes, .cycle, .vault]
            : [.workouts, .macros, .recipes, .vault]
    }

    var activeProviderState: AIProviderConfigState {
        providerStates[activeAIProvider] ?? KeychainStore.shared.configState(for: activeAIProvider)
    }

    var hasConfiguredAICredential: Bool {
        activeProviderState.hasCredential
    }

    var activeProviderSupportsImageGeneration: Bool {
        activeAIProvider == .gemini || activeAIProvider == .openai
    }

    static let dietaryOptions = [
        "High-Protein",
        "Gluten-Free",
        "Dairy-Free",
        "Nut-Free",
        "Egg-Free",
        "Soy-Free",
        "Vegetarian",
    ]

    private let db = DatabaseManager.shared
    private let keychain = KeychainStore.shared
    private let ai = AIProviderService.shared
    private let openAIOAuth = OpenAIOAuthService.shared
    private let cloudSync = CloudSyncService.shared
    private let exporter = ExportShareService.shared
    private let roastEngine = RoastEngine.shared
    private let notifications = NotificationService.shared
    private var toastTask: Task<Void, Never>?
    private var didRunLoadInRoast: Bool = false

    init() {
        keychain.migrateLegacySQLiteKeyIfNeeded(db: db)
        bootstrap()
    }

    func triggerInkWrite() {
        inkWriteEpoch &+= 1
    }

    func bootstrap() {
        let now = Date()
        todayDow = DatabaseManager.weekdayIndex(now)
        todayDate = DatabaseManager.isoDate(now)
        selectedDate = todayDate
        macroDate = todayDate
        cycleSelectedDate = todayDate
        displayedMonthAnchor = now
        cycleMonthAnchor = now

        cycleTrackingEnabled = db.getSetting("cycle_tracking_enabled", default: "1") != "0"
        if !cycleTrackingEnabled && activePillar == .cycle {
            activePillar = .workouts
        }

        roastModeEnabled = db.getSetting("roast_mode_enabled", default: "0") == "1"
        roastAudience = RoastAudience(rawValue: db.getSetting("roast_audience", default: RoastAudience.unisex.rawValue)) ?? .unisex
        roastNotificationsEnabled = db.getSetting("roast_notifications_enabled", default: "0") == "1"

        reloadWorkoutState()
        reloadMacroState()
        reloadCycleState()
        reloadAIState()

        let recs = db.listRecipes()
        savedRecipes = recs.saved
        discoverRecipes = recs.discover
        pickerResults = db.fuzzySearchExercises(query: "", limit: 25)

        if !didRunLoadInRoast {
            didRunLoadInRoast = true
            evaluateLoadInRoasts()
        }
    }

    func refreshAll() {
        LedgerHaptics.medium()
        bootstrap()
        cloudSync.refreshStatus()
        triggerInkWrite()
        showToast("Ledger refreshed")
    }

    func selectPillar(_ pillar: Pillar) {
        let resolved = (pillar == .cycle && !cycleTrackingEnabled) ? .workouts : pillar
        guard activePillar != resolved else { return }
        openDropdown = nil
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            activePillar = resolved
        }
    }

    func setCycleTrackingEnabled(_ enabled: Bool) {
        LedgerHaptics.medium()
        cycleTrackingEnabled = enabled
        db.setSetting("cycle_tracking_enabled", value: enabled ? "1" : "0")
        if !enabled && activePillar == .cycle {
            activePillar = .vault
        }
        showToast(enabled ? "Cycle tracker enabled" : "Cycle tracker hidden")
    }

    // MARK: - Workouts Actions

    func selectDate(_ isoDate: String) {
        LedgerHaptics.light()
        selectedDate = isoDate
        macroDate = isoDate
        displayedMonthAnchor = DatabaseManager.dateFromISO(isoDate)
        openVideoIds.removeAll()
        expandedExerciseIds.removeAll()
        showInlineRoutinePicker = false
        pickerOpen = false
        pickerTargetRoutineId = nil
        pickerMuscleRegion = .all
        pickerMuscleSubGroup = nil
        editRoutineMode = false
        editingRoutineId = nil
        reloadWorkoutState()
        reloadMacroState()
        triggerInkWrite()
    }

    func jumpToToday() {
        selectDate(todayDate)
        withAnimation(.easeInOut(duration: 0.2)) {
            showMonthlyCalendar = false
        }
    }

    func shiftDisplayedMonth(by delta: Int) {
        LedgerHaptics.light()
        displayedMonthAnchor = DatabaseManager.shiftMonth(displayedMonthAnchor, by: delta)
        monthSlots = db.getMonthDaySlots(forMonthAnchor: displayedMonthAnchor, todayDate: todayDate)
    }

    func toggleMonthlyCalendar() {
        LedgerHaptics.medium()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            showMonthlyCalendar.toggle()
        }
        if showMonthlyCalendar {
            monthSlots = db.getMonthDaySlots(forMonthAnchor: displayedMonthAnchor, todayDate: todayDate)
        }
    }

    func openRoutineManager(createNew: Bool = false) {
        LedgerHaptics.medium()
        routineAIError = nil
        routineManagerStartInCreate = createNew
        showRoutineManager = true
    }

    func openCustomExerciseStudio() {
        LedgerHaptics.medium()
        customExercises = db.listCustomExercises()
        showCustomExerciseStudio = true
    }

    func openWeightLog() {
        LedgerHaptics.medium()
        let unit = storage?.weightUnit ?? "lbs"
        weightLogs = db.listWeightLogs(displayUnit: unit)
        showWeightLog = true
    }

    func logBodyWeight(date: String, weight: Double, note: String = "") {
        guard weight > 0 else {
            showToast("Enter a valid weight")
            return
        }
        let unit = storage?.weightUnit ?? "lbs"
        db.upsertWeightLog(logDate: date, weight: weight, unit: unit, note: note)
        weightLogs = db.listWeightLogs(displayUnit: unit)
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        let formatted = weight.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(weight))"
            : String(format: "%.1f", weight)
        showToast("Logged \(formatted) \(unit.uppercased())")
    }

    func deleteBodyWeight(_ id: Int64) {
        db.deleteWeightLog(id: id)
        let unit = storage?.weightUnit ?? "lbs"
        weightLogs = db.listWeightLogs(displayUnit: unit)
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Weight entry removed")
    }

    func saveRoutineDetails(routineId: String, title: String, emblem: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            showToast("Enter a routine title")
            return
        }
        db.updateRoutineDetails(routineId: routineId, title: clean, emblem: emblem)
        LedgerHaptics.medium()
        reloadWorkoutState()
        editRoutineMode = false
        editingRoutineId = nil
        showToast("Routine updated")
    }

    func saveRoutineTitle(_ newTitle: String) {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let rid = editingRoutineId ?? workout?.routineId {
            db.updateRoutineTitle(routineId: rid, title: clean)
            LedgerHaptics.medium()
        } else {
            _ = db.createRoutine(title: clean, emblem: "", exerciseIds: [], assignWeekdays: [], assignDate: selectedDate)
            LedgerHaptics.heavy()
        }
        reloadWorkoutState()
        editRoutineMode = false
        editingRoutineId = nil
        showToast("Routine title saved")
    }

    func toggleVideo(_ key: String) {
        LedgerHaptics.light()
        if openVideoIds.contains(key) {
            openVideoIds.remove(key)
        } else {
            openVideoIds.insert(key)
        }
    }

    func toggleTrend(_ key: String) {
        LedgerHaptics.light()
        if openTrendIds.contains(key) {
            openTrendIds.remove(key)
        } else {
            openTrendIds.insert(key)
        }
    }

    func toggleExerciseExpanded(_ key: String) {
        LedgerHaptics.light()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            if expandedExerciseIds.contains(key) {
                expandedExerciseIds.remove(key)
                openVideoIds.remove(key)
            } else {
                expandedExerciseIds.insert(key)
            }
        }
    }

    func completeAndMinimizeExercise(_ ex: RoutineExerciseItem, key: String? = nil) {
        let expandKey = key ?? ex.id
        if ex.sets.isEmpty {
            db.upsertWorkoutSet(
                id: nil,
                sessionDate: selectedDate,
                exerciseId: ex.id,
                reps: ex.suggestedReps,
                weight: ex.suggestedWeight,
                completed: true
            )
        } else {
            for s in ex.sets where !s.completed {
                db.upsertWorkoutSet(
                    id: s.id,
                    sessionDate: selectedDate,
                    exerciseId: ex.id,
                    reps: s.reps,
                    weight: s.weight,
                    completed: true
                )
            }
        }
        reloadWorkoutState()
        LedgerHaptics.heavy()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            expandedExerciseIds.remove(expandKey)
            openVideoIds.remove(expandKey)
            expandedExerciseIds.remove(ex.id)
            openVideoIds.remove(ex.id)
        }
        showToast("Completed · \(ex.name)")
        evaluatePostWorkoutSetRoasts(exerciseId: ex.id, exerciseName: ex.name, loggedWeight: ex.sets.last?.weight ?? ex.suggestedWeight)
    }

    func addWorkingSet(for ex: RoutineExerciseItem) {
        let last = ex.sets.last
        let reps = last?.reps ?? ex.suggestedReps
        let weight = last?.weight ?? ex.suggestedWeight
        db.upsertWorkoutSet(
            id: nil,
            sessionDate: selectedDate,
            exerciseId: ex.id,
            reps: reps,
            weight: weight,
            completed: true
        )
        reloadWorkoutState()
        LedgerHaptics.heavy()
        showToast("Working set logged")
        evaluatePostWorkoutSetRoasts(exerciseId: ex.id, exerciseName: ex.name, loggedWeight: weight)
    }

    func updateSet(_ setItem: WorkoutSet, exerciseId: String, reps: Int, weight: Double, completed: Bool) {
        LedgerHaptics.medium()
        db.upsertWorkoutSet(
            id: setItem.id,
            sessionDate: selectedDate,
            exerciseId: exerciseId,
            reps: reps,
            weight: weight,
            completed: completed
        )
        reloadWorkoutState()
        if completed {
            let exName = workout?.exercises.first(where: { $0.id == exerciseId })?.name ?? "Exercise"
            evaluatePostWorkoutSetRoasts(exerciseId: exerciseId, exerciseName: exName, loggedWeight: weight)
        }
    }

    func deleteSet(_ setId: Int64) {
        db.deleteWorkoutSet(id: setId)
        reloadWorkoutState()
        LedgerHaptics.heavy()
        if selectedDate == todayDate {
            triggerSimpleWorkoutSkipRoast()
        }
    }

    func openExercisePicker(for routineId: String) {
        LedgerHaptics.light()
        showInlineRoutinePicker = false
        pickerTargetRoutineId = routineId
        pickerOpen = true
        refreshPickerResults()
    }

    func closeExercisePicker() {
        pickerOpen = false
        pickerTargetRoutineId = nil
        pickerQuery = ""
        pickerMuscleRegion = .all
        pickerMuscleSubGroup = nil
        customLinkedVideoFilename = ""
    }

    func searchExercises(_ query: String, region: MuscleRegion? = nil, subGroup: MuscleSubGroup?? = nil) {
        pickerQuery = query
        if let region {
            pickerMuscleRegion = region
        }
        if let subGroup {
            pickerMuscleSubGroup = subGroup
        }
        pickerOpen = true
        refreshPickerResults()
    }

    func refreshPickerResults() {
        let hasActiveFilter = pickerMuscleRegion != .all || pickerMuscleSubGroup != nil
        let limit = (hasActiveFilter || !pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? 80 : 25
        pickerResults = db.fuzzySearchExercises(
            query: pickerQuery,
            region: pickerMuscleRegion,
            subGroup: pickerMuscleSubGroup,
            limit: limit
        )
    }

    func addExerciseToCurrentDay(_ exerciseId: String, routineId: String? = nil) {
        let targetRid = routineId ?? pickerTargetRoutineId ?? workout?.routineId
        if let rid = targetRid {
            db.addExerciseToRoutine(routineId: rid, exerciseId: exerciseId)
            expandedExerciseIds.insert("\(rid)_\(exerciseId)")
        } else {
            let dayFull = workout?.dayFullName ?? "Custom"
            let createdRid = db.createRoutine(
                title: "\(dayFull) Routine",
                emblem: "",
                exerciseIds: [exerciseId],
                assignWeekdays: [],
                assignDate: selectedDate
            )
            expandedExerciseIds.insert("\(createdRid)_\(exerciseId)")
        }
        closeExercisePicker()
        reloadWorkoutState()
        LedgerHaptics.heavy()
        showToast("Added to routine")
    }

    func removeExercise(_ exerciseId: String, fromRoutine routineId: String) {
        db.removeExerciseFromRoutine(routineId: routineId, exerciseId: exerciseId)
        expandedExerciseIds.remove("\(routineId)_\(exerciseId)")
        openVideoIds.remove("\(routineId)_\(exerciseId)")
        expandedExerciseIds.remove(exerciseId)
        openVideoIds.remove(exerciseId)
        reloadWorkoutState()
        LedgerHaptics.heavy()
        showToast("Removed from routine")
    }

    func removeExerciseFromCurrentDay(_ exerciseId: String) {
        guard let rid = workout?.routineId else { return }
        removeExercise(exerciseId, fromRoutine: rid)
    }

    func createCustomExercise(muscleHint: String? = nil) {
        let clean = pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let existingRid = pickerTargetRoutineId ?? workout?.routineId
        let chosenHint = (muscleHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? muscleHint!
            : customQuickMuscleGroup.rawValue
        let created = db.createCustomExercise(
            name: clean,
            muscleHint: chosenHint,
            trackingType: "weighted",
            equipment: "",
            notes: "",
            videoFilename: customLinkedVideoFilename.isEmpty ? nil : customLinkedVideoFilename,
            routineId: existingRid
        )
        if let rid = existingRid {
            expandedExerciseIds.insert("\(rid)_\(created.id)")
        } else {
            let dayFull = workout?.dayFullName ?? "Custom"
            let newRid = db.createRoutine(
                title: "\(dayFull) Routine",
                emblem: "",
                exerciseIds: [created.id],
                assignWeekdays: [],
                assignDate: selectedDate
            )
            expandedExerciseIds.insert("\(newRid)_\(created.id)")
        }
        closeExercisePicker()
        pickerResults = db.fuzzySearchExercises(query: "", limit: 25)
        reloadWorkoutState()
        LedgerHaptics.heavy()
        showToast("Added custom: \(clean)")
    }

    func createCustomExerciseOnly(name: String, muscleHint: String = "Custom", videoFilename: String?) -> Exercise {
        let ex = db.createCustomExercise(
            name: name,
            muscleHint: muscleHint,
            trackingType: "weighted",
            equipment: "",
            notes: "",
            videoFilename: videoFilename,
            routineId: nil
        )
        customExercises = db.listCustomExercises()
        pickerResults = db.fuzzySearchExercises(query: pickerQuery, region: pickerMuscleRegion, subGroup: pickerMuscleSubGroup, limit: 25)
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        return ex
    }

    @discardableResult
    func createCustomExerciseFull(
        name: String,
        muscleHint: String,
        trackingType: String,
        equipment: String,
        notes: String,
        videoFilename: String?,
        addToCurrentDay: Bool = false
    ) -> Exercise {
        let rid = addToCurrentDay ? workout?.routineId : nil
        let ex = db.createCustomExercise(
            name: name,
            muscleHint: muscleHint,
            trackingType: trackingType,
            equipment: equipment,
            notes: notes,
            videoFilename: videoFilename,
            routineId: rid
        )
        if addToCurrentDay && rid == nil {
            let dayFull = workout?.dayFullName ?? "Custom"
            _ = db.createRoutine(
                title: "\(dayFull) Routine",
                exerciseIds: [ex.id],
                assignWeekdays: [],
                assignDate: selectedDate
            )
        }
        pickerResults = db.fuzzySearchExercises(query: pickerQuery, limit: 25)
        reloadWorkoutState()
        LedgerHaptics.heavy()
        showToast("Saved custom: \(ex.name)")
        return ex
    }

    func updateCustomExercise(
        id: String,
        name: String,
        muscleHint: String,
        trackingType: String,
        equipment: String,
        notes: String,
        videoFilename: String?
    ) {
        db.updateCustomExercise(
            id: id,
            name: name,
            muscleHint: muscleHint,
            trackingType: trackingType,
            equipment: equipment,
            notes: notes,
            videoFilename: videoFilename
        )
        pickerResults = db.fuzzySearchExercises(query: pickerQuery, limit: 25)
        reloadWorkoutState()
        LedgerHaptics.medium()
        showToast("Updated \(name)")
    }

    func deleteCustomExercise(_ id: String) {
        db.deleteCustomExercise(id: id)
        pickerResults = db.fuzzySearchExercises(query: pickerQuery, limit: 25)
        reloadWorkoutState()
        LedgerHaptics.heavy()
        showToast("Custom exercise deleted")
    }

    func createRoutine(
        title: String,
        emblem: String = "",
        exerciseIds: [String],
        weekdays: [Int],
        scheduleWeeks: Int = RoutineScheduleSpan.defaultSpan.rawValue,
        assignSelectedDate: Bool
    ) {
        _ = db.createRoutine(
            title: title,
            emblem: emblem,
            exerciseIds: exerciseIds,
            assignWeekdays: weekdays,
            scheduleWeeks: scheduleWeeks,
            startDate: selectedDate,
            assignDate: assignSelectedDate ? selectedDate : nil
        )
        reloadWorkoutState()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("Created routine: \(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Custom Routine" : title)")
    }

    func generateRoutineForMe(
        prompt: String,
        emblem: String = "",
        weekdays: [Int],
        scheduleWeeks: Int = RoutineScheduleSpan.defaultSpan.rawValue,
        assignSelectedDate: Bool,
        includeCustomExercises: Bool = true
    ) async -> GeneratedRoutinePlan? {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            showToast("Describe what you want to train")
            return nil
        }

        LedgerHaptics.medium()
        isGeneratingRoutine = true
        routineAIError = nil
        defer { aiRunLogs = db.listAIRunLogs() }

        do {
            let plan = try await ai.buildRoutine(
                userInstruction: clean,
                includeCustomExercises: includeCustomExercises
            )
            _ = db.createRoutine(
                title: plan.title,
                emblem: emblem,
                exerciseIds: plan.exercises.map(\.id),
                assignWeekdays: weekdays,
                scheduleWeeks: scheduleWeeks,
                startDate: selectedDate,
                assignDate: assignSelectedDate ? selectedDate : nil
            )
            reloadWorkoutState()
            isGeneratingRoutine = false
            LedgerHaptics.heavy()
            triggerInkWrite()
            showToast("Built routine: \(plan.title)")
            return plan
        } catch {
            isGeneratingRoutine = false
            routineAIError = error.localizedDescription
            return nil
        }
    }

    func updateRoutine(
        id: String,
        title: String,
        emblem: String = "",
        exerciseIds: [String],
        weekdays: [Int],
        scheduleWeeks: Int = RoutineScheduleSpan.defaultSpan.rawValue,
        rescheduleFuture: Bool = true
    ) {
        db.updateRoutine(
            id: id,
            title: title,
            emblem: emblem,
            exerciseIds: exerciseIds,
            assignWeekdays: weekdays,
            scheduleWeeks: scheduleWeeks,
            startDate: selectedDate,
            rescheduleFuture: rescheduleFuture
        )
        reloadWorkoutState()
        LedgerHaptics.medium()
        triggerInkWrite()
        showToast("Updated routine")
    }

    func deleteRoutine(_ id: String) {
        db.deleteRoutine(id: id)
        expandedExerciseIds.removeAll()
        openVideoIds.removeAll()
        openTrendIds.removeAll()
        editRoutineMode = false
        editingRoutineId = nil
        if pickerTargetRoutineId == id {
            closeExercisePicker()
        }
        reloadWorkoutState()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("Deleted routine")
    }

    func deleteAllRoutines() {
        db.deleteAllRoutines()
        expandedExerciseIds.removeAll()
        openVideoIds.removeAll()
        openTrendIds.removeAll()
        editRoutineMode = false
        editingRoutineId = nil
        showInlineRoutinePicker = false
        closeExercisePicker()
        reloadWorkoutState()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("All routines deleted")
    }

    func toggleRoutineWeekday(routineId: String, dayOfWeek: Int, scheduleWeeks: Int = RoutineScheduleSpan.defaultSpan.rawValue) {
        LedgerHaptics.medium()
        db.toggleRoutineWeekday(
            routineId: routineId,
            dayOfWeek: dayOfWeek,
            scheduleWeeks: scheduleWeeks,
            fromDate: selectedDate
        )
        reloadWorkoutState()
    }

    func updateRoutineScheduleWeeks(routineId: String, scheduleWeeks: Int) {
        LedgerHaptics.medium()
        db.updateRoutineScheduleWeeks(routineId: routineId, scheduleWeeks: scheduleWeeks, startDate: selectedDate)
        reloadWorkoutState()
        let span = RoutineScheduleSpan.fromWeeks(scheduleWeeks)
        showToast("Schedule set to \(span.label)")
    }

    func assignRoutine(_ routineId: String, scope: InlineAssignScope) {
        LedgerHaptics.medium()
        let message: String
        switch scope {
        case .thisDateOnly:
            db.assignRoutineToDate(routineId: routineId, sessionDate: selectedDate)
            message = "Added to \(DatabaseManager.shortDateLabel(selectedDate))"
        case .weeks(let span):
            db.assignRoutineForWeeks(routineId: routineId, weeks: span.rawValue, startingFrom: selectedDate)
            message = "Scheduled for \(span.label)"
        }
        expandedExerciseIds.removeAll()
        reloadWorkoutState()
        triggerInkWrite()
        showToast(message)
    }

    func assignRoutine(_ routineId: String, toSelectedDateOnly: Bool) {
        assignRoutine(routineId, scope: toSelectedDateOnly ? .thisDateOnly : .weeks(.defaultSpan))
    }

    func removalInfo(forRoutineId routineId: String, title: String) -> RoutineRemovalInfo {
        let info = db.remainingScheduleInfo(routineId: routineId, fromDate: selectedDate)
        return RoutineRemovalInfo(
            routineId: routineId,
            title: title,
            sessionDate: selectedDate,
            displayDateShort: DatabaseManager.shortDateLabel(selectedDate),
            remainingCount: info.count,
            hasRecurringWeekly: info.hasRecurringWeekly
        )
    }

    func unassignRoutineAndRemaining(_ routineId: String) {
        LedgerHaptics.heavy()
        let removed = db.removeRoutineFromDateAndRemaining(routineId: routineId, fromDate: selectedDate)
        if editingRoutineId == routineId {
            editingRoutineId = nil
            editRoutineMode = false
        }
        if pickerTargetRoutineId == routineId {
            closeExercisePicker()
        }
        expandedExerciseIds.removeAll()
        openVideoIds.removeAll()
        reloadWorkoutState()
        triggerInkWrite()
        showToast(removed > 1 ? "Removed \(removed) remaining entries" : "Removed from remaining schedule")
        if selectedDate == todayDate {
            triggerSimpleWorkoutSkipRoast()
        }
    }

    func unassignRoutine(_ routineId: String, fromSelectedDateOnly: Bool) {
        if fromSelectedDateOnly {
            LedgerHaptics.heavy()
            db.removeRoutineFromDate(routineId: routineId, sessionDate: selectedDate)
            if editingRoutineId == routineId {
                editingRoutineId = nil
                editRoutineMode = false
            }
            if pickerTargetRoutineId == routineId {
                closeExercisePicker()
            }
            expandedExerciseIds.removeAll()
            openVideoIds.removeAll()
            reloadWorkoutState()
            triggerInkWrite()
            showToast("Removed from \(DatabaseManager.shortDateLabel(selectedDate))")
            if selectedDate == todayDate {
                triggerSimpleWorkoutSkipRoast()
            }
        } else {
            unassignRoutineAndRemaining(routineId)
        }
    }

    func toggleRoutineOnSelectedDate(_ routineId: String) {
        if workout?.routineIds.contains(routineId) == true {
            unassignRoutine(routineId, fromSelectedDateOnly: true)
        } else {
            assignRoutine(routineId, scope: .thisDateOnly)
        }
    }

    func removeRoutineFromSelectedDateOnly() {
        db.clearDateSchedule(sessionDate: selectedDate)
        expandedExerciseIds.removeAll()
        openVideoIds.removeAll()
        editRoutineMode = false
        editingRoutineId = nil
        closeExercisePicker()
        reloadWorkoutState()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("Cleared for \(DatabaseManager.shortDateLabel(selectedDate))")
        if selectedDate == todayDate {
            triggerSimpleWorkoutSkipRoast()
        }
    }

    func removeRoutineFromWeeklyDay() {
        db.clearWeekdaySchedule(dayOfWeek: selectedDow, clearOverrideForDate: selectedDate)
        expandedExerciseIds.removeAll()
        openVideoIds.removeAll()
        editRoutineMode = false
        editingRoutineId = nil
        closeExercisePicker()
        reloadWorkoutState()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("Cleared from weekly schedule")
    }

    private func reloadWorkoutState() {
        routines = db.listRoutines(referenceDate: selectedDate)
        customExercises = db.listCustomExercises()
        weekSlots = db.getWeekDaySlots(containing: selectedDate, todayDate: todayDate)
        monthSlots = db.getMonthDaySlots(forMonthAnchor: displayedMonthAnchor, todayDate: todayDate)
        workout = db.getDayWorkout(sessionDate: selectedDate)
        let metrics = db.getStorageMetrics()
        storage = metrics
        weightLogs = db.listWeightLogs(displayUnit: metrics.weightUnit)
    }

    // MARK: - Diet & Macros Actions

    func selectMacroDate(_ isoDate: String) {
        LedgerHaptics.light()
        macroDate = isoDate
        reloadMacroState()
        triggerInkWrite()
    }

    func shiftMacroDate(by delta: Int) {
        selectMacroDate(DatabaseManager.shiftISODate(macroDate, byDays: delta))
    }

    func updateMacroTargets(_ targets: MacroTargets) {
        db.saveMacroTargets(targets)
        reloadMacroState()
        LedgerHaptics.medium()
        showToast("Macro targets saved")
    }

    func addMacroEntry(
        mealSlot: String,
        name: String,
        portionEaten: MealPortionEaten = .full,
        kcal: Int,
        proteinG: Int,
        carbsG: Int,
        fatG: Int,
        sodiumMg: Int = 0,
        sugarG: Int = 0,
        cholesterolMg: Int = 0,
        recipeId: String? = nil,
        notes: String = "",
        saveToPrevious: Bool = true
    ) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            showToast("Enter a meal or food name")
            return
        }
        let loggedKcal = portionEaten.scale(kcal)
        let loggedP = portionEaten.scale(proteinG)
        let loggedC = portionEaten.scale(carbsG)
        let loggedF = portionEaten.scale(fatG)
        let loggedNa = portionEaten.scale(sodiumMg)
        let loggedSugar = portionEaten.scale(sugarG)
        let loggedChol = portionEaten.scale(cholesterolMg)

        db.addMacroLog(
            logDate: macroDate,
            mealSlot: mealSlot,
            name: clean,
            servings: portionEaten.rawValue,
            kcal: loggedKcal,
            proteinG: loggedP,
            carbsG: loggedC,
            fatG: loggedF,
            sodiumMg: loggedNa,
            sugarG: loggedSugar,
            cholesterolMg: loggedChol,
            recipeId: recipeId,
            notes: notes,
            saveAsReusableMeal: saveToPrevious && (recipeId?.isEmpty ?? true),
            reusableBase: (kcal, proteinG, carbsG, fatG, sodiumMg, sugarG, cholesterolMg)
        )
        reloadMacroState()
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast(portionEaten == .full ? "Logged \(clean)" : "Logged \(portionEaten.shortLabel) · \(clean)")
        evaluatePostMealRoasts(mealName: clean, baseKcal: kcal, loggedKcal: loggedKcal, portion: portionEaten, dateISO: macroDate)
    }

    func logSavedMeal(_ meal: SavedMeal, mealSlot: String? = nil, servings: Double = 1.0) {
        let mult = max(0.25, servings)
        let targetSlot = (mealSlot?.isEmpty == false) ? mealSlot! : meal.defaultMealSlot
        let loggedKcal = Int(round(Double(meal.kcal) * mult))
        db.addMacroLog(
            logDate: macroDate,
            mealSlot: targetSlot,
            name: meal.name,
            servings: mult,
            kcal: loggedKcal,
            proteinG: Int(round(Double(meal.proteinG) * mult)),
            carbsG: Int(round(Double(meal.carbsG) * mult)),
            fatG: Int(round(Double(meal.fatG) * mult)),
            sodiumMg: Int(round(Double(meal.sodiumMg) * mult)),
            sugarG: Int(round(Double(meal.sugarG) * mult)),
            cholesterolMg: Int(round(Double(meal.cholesterolMg) * mult)),
            recipeId: nil,
            notes: meal.notes,
            saveAsReusableMeal: false
        )
        db.recordSavedMealUsage(id: meal.id)
        reloadMacroState()
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Logged \(meal.name)")
        let portion = MealPortionEaten.fromServings(mult) ?? .full
        evaluatePostMealRoasts(mealName: meal.name, baseKcal: meal.kcal, loggedKcal: loggedKcal, portion: portion, dateISO: macroDate)
    }

    func deleteSavedMeal(_ id: String) {
        db.deleteSavedMeal(id: id)
        reloadMacroState()
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Removed from previous meals")
    }

    func logRecipeToMacros(_ recipe: Recipe, servings: Double = 1.0, targetDate: String? = nil) {
        let mult = max(0.25, servings)
        let logDate = targetDate ?? macroDate
        let slot = ["Breakfast", "Lunch", "Dinner", "Snacks"].contains(recipe.mealType) ? recipe.mealType : "Dinner"
        let noteText: String = {
            if let portion = MealPortionEaten.fromServings(mult) {
                return portion == .full ? "From saved recipe" : "\(portion.shortLabel) eaten · From saved recipe"
            }
            return String(format: "%.2g servings", mult)
        }()
        db.addMacroLog(
            logDate: logDate,
            mealSlot: slot,
            name: recipe.title,
            servings: mult,
            kcal: Int(round(Double(recipe.kcal) * mult)),
            proteinG: Int(round(Double(recipe.proteinG) * mult)),
            carbsG: Int(round(Double(recipe.carbsG) * mult)),
            fatG: Int(round(Double(recipe.fatG) * mult)),
            sodiumMg: Int(round(Double(recipe.sodiumMg) * mult)),
            sugarG: Int(round(Double(recipe.sugarG) * mult)),
            cholesterolMg: Int(round(Double(recipe.cholesterolMg) * mult)),
            recipeId: recipe.id,
            notes: noteText
        )
        if logDate == macroDate {
            reloadMacroState()
        }
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Logged to Macros")
        let loggedKcal = Int(round(Double(recipe.kcal) * mult))
        let portion = MealPortionEaten.fromServings(mult) ?? .full
        evaluatePostMealRoasts(mealName: recipe.title, baseKcal: recipe.kcal, loggedKcal: loggedKcal, portion: portion, dateISO: logDate)
    }

    func macroHistory(for metric: MacroMetric, days: Int) -> [MacroHistoryPoint] {
        db.macroHistoryPoints(metric: metric, endingAt: macroDate, days: days)
    }

    func deleteMacroEntry(_ id: Int64) {
        let deletedEntry = dailyMacros.entries.first { $0.id == id }
        db.deleteMacroLog(id: id)
        reloadMacroState()
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Macro entry removed")
        if let deletedEntry, deletedEntry.logDate == todayDate {
            if let hit = roastEngine.evaluate(
                trigger: .mealGuiltDeleteOrTiny,
                domain: .macros,
                severity: .low,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": deletedEntry.name]
            ) {
                dispatchRoastResult(hit, notifId: "meal_delete", title: "Gristle Saw That")
            }
        }
    }

    func estimateMealWithAI(description: String, imageData: Data? = nil) async -> EstimatedMealMacros? {
        let clean = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || imageData != nil else {
            showToast("Describe your meal or attach a photo")
            return nil
        }
        LedgerHaptics.medium()
        isEstimatingMacros = true
        macroAIError = nil
        defer { aiRunLogs = db.listAIRunLogs() }
        do {
            let est = try await ai.estimateMealMacros(description: clean, imageData: imageData)
            isEstimatingMacros = false
            return est
        } catch {
            isEstimatingMacros = false
            macroAIError = error.localizedDescription
            return nil
        }
    }

    private func reloadMacroState() {
        macroTargets = db.getMacroTargets()
        dailyMacros = db.listMacroLogs(forDate: macroDate)
        recentKcalPoints = db.recentDailyKcalPoints(endingAt: macroDate, days: 7)
        savedMeals = db.listSavedMeals(limit: 200)
    }

    // MARK: - Cycle Tracking Actions

    func selectCycleDate(_ isoDate: String) {
        LedgerHaptics.light()
        cycleSelectedDate = isoDate
        cycleMonthAnchor = DatabaseManager.dateFromISO(isoDate)
    }

    func shiftCycleMonth(by delta: Int) {
        LedgerHaptics.light()
        cycleMonthAnchor = DatabaseManager.shiftMonth(cycleMonthAnchor, by: delta)
    }

    func cycleLog(forDate isoDate: String) -> CycleLogEntry? {
        cycleLogs.first { $0.logDate == isoDate }
    }

    func saveCycleLog(
        date: String,
        flow: CycleFlowLevel,
        symptoms: [String],
        mood: String,
        energy: Int,
        bbt: Double?,
        notes: String
    ) {
        let entry = CycleLogEntry(
            logDate: date,
            flow: flow,
            symptoms: symptoms,
            mood: mood,
            energy: energy,
            bbt: bbt,
            notes: notes,
            updatedAt: DatabaseManager.nowISO()
        )
        db.upsertCycleLog(entry)
        reloadCycleState()
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Saved cycle entry")
    }

    func deleteCycleLog(date: String) {
        db.deleteCycleLog(logDate: date)
        reloadCycleState()
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Cycle entry cleared")
    }

    private func reloadCycleState() {
        cycleLogs = db.listAllCycleLogs()
        cycleSummary = db.computeCycleSummary(todayDate: todayDate)
    }

    // MARK: - Recipes Actions

    func filteredRecipes(in tab: RecipeTab) -> [Recipe] {
        let pool = tab == .saved ? savedRecipes : discoverRecipes
        return pool.filter { recipeMatchesFilters($0) }
    }

    private func recipeMatchesFilters(_ rec: Recipe) -> Bool {
        if mealFilter != .all {
            let rm = rec.mealType.lowercased()
            let t = rec.title.lowercased()
            if rm != mealFilter.rawValue.lowercased() && !t.contains(mealFilter.rawValue.lowercased()) {
                return false
            }
        }
        for df in dietaryFilters {
            let tags = rec.dietaryTags.map { $0.lowercased() }
            let allergens = rec.allergens.map { $0.lowercased() }
            let ingText = rec.ingredients.joined(separator: " ").lowercased()
            let titleText = rec.title.lowercased()

            switch df {
            case "High-Protein":
                if !tags.contains("high-protein") && rec.proteinG < 28 { return false }
            case "Gluten-Free":
                if !tags.contains("gluten-free") && allergens.contains(where: { $0.contains("wheat") || $0.contains("gluten") }) { return false }
            case "Dairy-Free":
                if !tags.contains("dairy-free") && allergens.contains(where: { $0.contains("dairy") || $0.contains("milk") }) { return false }
            case "Nut-Free":
                if !tags.contains("nut-free") && allergens.contains(where: { $0.contains("nut") || $0.contains("peanut") }) { return false }
            case "Egg-Free":
                if !tags.contains("egg-free") && allergens.contains(where: { $0.contains("egg") }) { return false }
            case "Soy-Free":
                if !tags.contains("soy-free") && allergens.contains(where: { $0.contains("soy") }) { return false }
            case "Vegetarian":
                let meats = ["chicken", "beef", "steak", "pork", "turkey", "salmon", "shrimp", "fish", "bacon", "sausage", "lamb", "tuna"]
                let combined = "\(titleText) \(ingText)"
                let hasMeat = meats.contains { combined.contains($0) }
                if !tags.contains("vegetarian") && (hasMeat || allergens.contains(where: { $0.contains("fish") || $0.contains("shellfish") })) {
                    return false
                }
            default:
                break
            }
        }
        return true
    }

    func toggleDietaryFilter(_ option: String) {
        LedgerHaptics.light()
        if let idx = dietaryFilters.firstIndex(of: option) {
            dietaryFilters.remove(at: idx)
        } else {
            dietaryFilters.append(option)
        }
    }

    func toggleRecipeSave(_ id: String) {
        guard let updated = db.toggleRecipeSaved(id: id) else { return }
        let recs = db.listRecipes()
        savedRecipes = recs.saved
        discoverRecipes = recs.discover
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast(updated.isSaved ? "Saved to ledger" : "Moved to discover")
    }

    func saveCookedPhoto(recipeId: String, rawData: Data) {
        if db.saveCookedPhoto(recipeId: recipeId, rawImageData: rawData) {
            let recs = db.listRecipes()
            savedRecipes = recs.saved
            discoverRecipes = recs.discover
            storage = db.getStorageMetrics()
            LedgerHaptics.heavy()
            showToast("Cooked dish photo saved")
        } else {
            showToast("Could not save image")
        }
    }

    func createManualRecipe(_ recipe: Recipe, rawImageData: Data?) {
        let created = db.createManualRecipe(recipe, rawImageData: rawImageData)
        let recs = db.listRecipes()
        savedRecipes = recs.saved
        discoverRecipes = recs.discover
        recipeTab = .saved
        expandedRecipeId = created.id
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("Created recipe: \(created.title)")
    }

    func deleteRecipe(_ id: String) {
        db.deleteRecipe(id: id)
        if expandedRecipeId == id {
            expandedRecipeId = nil
        }
        let recs = db.listRecipes()
        savedRecipes = recs.saved
        discoverRecipes = recs.discover
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        showToast("Recipe deleted")
    }

    func clearRecipePhoto(recipeId: String) {
        db.clearRecipePhoto(recipeId: recipeId)
        let recs = db.listRecipes()
        savedRecipes = recs.saved
        discoverRecipes = recs.discover
        storage = db.getStorageMetrics()
        LedgerHaptics.medium()
        showToast("Photo removed")
    }

    func generateAIImage(for recipe: Recipe) async -> String? {
        guard hasConfiguredAICredential else {
            return "Connect an OpenAI or Gemini API key in Vault first."
        }
        guard activeProviderSupportsImageGeneration else {
            return AIProviderError.imageGenerationUnsupported(activeAIProvider).localizedDescription
        }
        LedgerHaptics.medium()
        generatingImageRecipeId = recipe.id
        defer { aiRunLogs = db.listAIRunLogs() }
        do {
            let imgData = try await ai.generateRecipeImage(title: recipe.title, ingredients: recipe.ingredients)
            if db.saveRecipeImage(recipeId: recipe.id, rawImageData: imgData, source: "ai_generated") {
                let recs = db.listRecipes()
                savedRecipes = recs.saved
                discoverRecipes = recs.discover
                storage = db.getStorageMetrics()
                generatingImageRecipeId = nil
                LedgerHaptics.heavy()
                showToast("AI dish image generated")
                return nil
            } else {
                generatingImageRecipeId = nil
                return "Generated image could not be saved."
            }
        } catch {
            generatingImageRecipeId = nil
            return error.localizedDescription
        }
    }

    func importRecipeWithAI(rawText: String) async -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Paste recipe text, a webpage link, or choose a file first."
        }

        // Fast path if the user picked an already structured Velda recipe JSON
        if let jsonData = trimmed.data(using: .utf8) {
            if let wrapped = try? JSONDecoder().decode(VeldaRecipeSharePayload.self, from: jsonData) {
                db.importSingleRecipe(wrapped.recipe)
                let recs = db.listRecipes()
                savedRecipes = recs.saved
                discoverRecipes = recs.discover
                recipeTab = .saved
                storage = db.getStorageMetrics()
                LedgerHaptics.heavy()
                triggerInkWrite()
                showToast("Imported recipe: \(wrapped.recipe.title)")
                return nil
            }
            if let bare = try? JSONDecoder().decode(Recipe.self, from: jsonData) {
                db.importSingleRecipe(bare)
                let recs = db.listRecipes()
                savedRecipes = recs.saved
                discoverRecipes = recs.discover
                recipeTab = .saved
                storage = db.getStorageMetrics()
                LedgerHaptics.heavy()
                triggerInkWrite()
                showToast("Imported recipe: \(bare.title)")
                return nil
            }
        }

        guard hasConfiguredAICredential else {
            return "Connect an AI provider key or ChatGPT sign-in in Vault to import recipes with AI."
        }

        LedgerHaptics.medium()
        isImportingRecipeAI = true
        defer { aiRunLogs = db.listAIRunLogs() }
        do {
            let parsed = try await ai.parseImportedRecipe(rawContent: trimmed)
            db.importSingleRecipe(parsed)
            let recs = db.listRecipes()
            savedRecipes = recs.saved
            discoverRecipes = recs.discover
            recipeTab = .saved
            storage = db.getStorageMetrics()
            isImportingRecipeAI = false
            LedgerHaptics.heavy()
            triggerInkWrite()
            showToast("Imported recipe: \(parsed.title)")
            return nil
        } catch {
            isImportingRecipeAI = false
            return error.localizedDescription
        }
    }

    func crawlRecipes() async {
        let q = discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            showToast("Enter a dish or craving")
            return
        }
        LedgerHaptics.medium()
        isDiscovering = true
        discoverError = nil
        defer { aiRunLogs = db.listAIRunLogs() }

        do {
            let found = try await ai.discoverRecipes(
                query: q,
                mealType: mealFilter,
                dietaryFilters: dietaryFilters,
                cacheMediaDir: db.cacheMediaDir
            )
            db.insertDiscoveredRecipes(found)
            let recs = db.listRecipes()
            savedRecipes = recs.saved
            discoverRecipes = recs.discover
            storage = db.getStorageMetrics()
            isDiscovering = false
            recipeTab = .discover
            LedgerHaptics.heavy()
            triggerInkWrite()
            showToast("Found \(found.count) verified recipes")
        } catch {
            isDiscovering = false
            discoverError = error.localizedDescription
        }
    }

    // MARK: - AI Provider & Vault Actions

    func reloadAIState() {
        let sqlRaw = db.getSetting("active_ai_provider", default: "")
        let resolved = keychain.resolveActiveProvider(sqlValue: sqlRaw)
        activeAIProvider = resolved
        if sqlRaw != resolved.rawValue {
            db.setSetting("active_ai_provider", value: resolved.rawValue)
        }
        keychain.setPreferredProvider(resolved)

        var map: [AIProvider: AIProviderConfigState] = [:]
        var efforts: [AIProvider: AIEffortLevel] = [:]
        for p in AIProvider.allCases {
            map[p] = keychain.configState(for: p)
            let rawEffort = db.getSetting(p.effortSettingKey, default: AIEffortLevel.low.rawValue)
            efforts[p] = AIEffortLevel(rawValue: rawEffort) ?? .low
        }
        providerStates = map
        providerEffortLevels = efforts
        aiRunLogs = db.listAIRunLogs()
        storage = db.getStorageMetrics()
    }

    func effortLevel(for provider: AIProvider) -> AIEffortLevel {
        providerEffortLevels[provider] ?? .low
    }

    func setEffortLevel(_ level: AIEffortLevel, for provider: AIProvider) {
        LedgerHaptics.light()
        providerEffortLevels[provider] = level
        db.setSetting(provider.effortSettingKey, value: level.rawValue)
    }

    func reloadAIRunHistory() {
        aiRunLogs = db.listAIRunLogs()
    }

    func clearAIRunHistory() {
        LedgerHaptics.heavy()
        db.clearAIRunLogs()
        aiRunLogs = []
        storage = db.getStorageMetrics()
        showToast("Cleared API run history")
    }

    func selectAIProvider(_ provider: AIProvider) {
        LedgerHaptics.light()
        activeAIProvider = provider
        db.setSetting("active_ai_provider", value: provider.rawValue)
        keychain.setPreferredProvider(provider)
        lastPingResult = nil
        discoverError = nil
        routineAIError = nil
        macroAIError = nil
        reloadAIState()
    }

    func setAuthMode(_ mode: AIAuthMode, for provider: AIProvider) {
        LedgerHaptics.light()
        keychain.setAuthMode(mode, for: provider)
        lastPingResult = nil
        reloadAIState()
    }

    func testAIProvider(_ provider: AIProvider, draftKey: String) async -> AIPingResult {
        LedgerHaptics.medium()
        isTestingAI = true
        let mode = keychain.authMode(for: provider)
        let cleanDraft = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = await ai.testPing(
            provider: provider,
            authMode: mode,
            overrideKey: cleanDraft.isEmpty ? nil : cleanDraft
        )
        isTestingAI = false
        lastPingResult = result

        if result.success {
            if !cleanDraft.isEmpty && mode == .apiKey {
                _ = keychain.set(cleanDraft, forKey: KeychainStore.apiKeyIdentifier(for: provider))
            }
            db.setSetting("active_ai_provider", value: provider.rawValue)
            keychain.setPreferredProvider(provider)
            keychain.saveVerifiedPing(result)
            reloadAIState()
            LedgerHaptics.heavy()
            showToast("\(provider.displayName) verified · \(result.latencyMs) ms")
        } else {
            keychain.clearVerification(for: provider, mode: mode)
            reloadAIState()
            showToast("Ping failed")
        }
        return result
    }

    func saveOrOverrideAPIKey(_ key: String, for provider: AIProvider) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            showToast("Paste a valid API key")
            return
        }
        keychain.setAuthMode(.apiKey, for: provider)
        let saved = keychain.set(clean, forKey: KeychainStore.apiKeyIdentifier(for: provider))
        guard saved else {
            let code = keychain.lastErrorStatus ?? -1
            showToast("Keychain error (\(code)) — could not save key")
            return
        }
        db.setSetting("active_ai_provider", value: provider.rawValue)
        keychain.setPreferredProvider(provider)
        keychain.clearVerification(for: provider, mode: .apiKey)
        lastPingResult = nil
        discoverError = nil
        routineAIError = nil
        macroAIError = nil
        reloadAIState()
        LedgerHaptics.heavy()
        showToast("\(provider.displayName) key saved on this device")
    }

    func signInWithOpenAI() async {
        LedgerHaptics.medium()
        isSigningInOpenAI = true
        lastPingResult = nil
        do {
            let email = try await openAIOAuth.signInWithChatGPT()
            keychain.setAuthMode(.signIn, for: .openai)
            isSigningInOpenAI = false
            reloadAIState()
            LedgerHaptics.heavy()
            showToast("Signed in: \(email)")
            _ = await testAIProvider(.openai, draftKey: "")
        } catch {
            isSigningInOpenAI = false
            showToast(error.localizedDescription)
        }
    }

    func signOutOpenAI() {
        openAIOAuth.signOut()
        lastPingResult = nil
        reloadAIState()
        LedgerHaptics.heavy()
        showToast("Signed out of ChatGPT")
    }

    func clearProviderCredential(for provider: AIProvider) {
        keychain.delete(forKey: KeychainStore.apiKeyIdentifier(for: provider))
        keychain.clearVerification(for: provider, mode: .apiKey)
        if provider == .openai {
            openAIOAuth.signOut()
        }
        lastPingResult = nil
        reloadAIState()
        LedgerHaptics.heavy()
        showToast("Cleared \(provider.displayName) credential")
    }

    // MARK: - iCloud, Export, Share & Data Wipe Actions

    func syncToICloud() async {
        LedgerHaptics.medium()
        let snap = db.exportAllDomainSnapshot()
        let ok = await cloudSync.pushSnapshotToCloudKit(snap)
        if ok {
            LedgerHaptics.heavy()
            showToast("Synced to private iCloud")
        } else if let err = cloudSync.lastError {
            showToast(err)
        }
    }

    func pullFromICloud() async {
        LedgerHaptics.medium()
        if let snap = await cloudSync.pullSnapshotFromCloudKit() {
            db.importSnapshot(snap, merge: true)
            bootstrap()
            LedgerHaptics.heavy()
            triggerInkWrite()
            showToast("Merged private iCloud data")
        } else if let err = cloudSync.lastError {
            showToast(err)
        }
    }

    func backupToICloudDrive() -> URL? {
        LedgerHaptics.medium()
        let snap = db.exportAllDomainSnapshot()
        if let url = cloudSync.writeICloudDriveBackup(snap) {
            LedgerHaptics.heavy()
            showToast("Saved iCloud Drive backup")
            return url
        } else if let err = cloudSync.lastError {
            showToast(err)
        }
        return nil
    }

    func prepareExportFile(domain: ExportDomain, format: ExportFormat) -> URL? {
        do {
            LedgerHaptics.medium()
            return try exporter.createDomainExportFile(domain: domain, format: format)
        } catch {
            showToast("Export failed: \(error.localizedDescription)")
            return nil
        }
    }

    func prepareRecipeShareFile(_ recipe: Recipe, format: ExportFormat) -> URL? {
        do {
            LedgerHaptics.medium()
            return try exporter.createRecipeShareFile(recipe, format: format)
        } catch {
            showToast("Share failed: \(error.localizedDescription)")
            return nil
        }
    }

    func prepareRoutineShareFile(_ routine: RoutineSummary, format: ExportFormat) -> URL? {
        do {
            LedgerHaptics.medium()
            return try exporter.createRoutineShareFile(routine, format: format)
        } catch {
            showToast("Share failed: \(error.localizedDescription)")
            return nil
        }
    }

    func importJSONFile(from url: URL) {
        do {
            let result = try exporter.parseImportedJSON(from: url)
            switch result {
            case .fullSnapshot(let snap):
                db.importSnapshot(snap, merge: true)
                bootstrap()
                showToast("Imported ledger backup")
            case .singleRoutine(let rt):
                _ = db.importSingleRoutine(rt)
                reloadWorkoutState()
                showToast("Imported routine: \(rt.title)")
            case .singleRecipe(let rec):
                db.importSingleRecipe(rec)
                let recs = db.listRecipes()
                savedRecipes = recs.saved
                discoverRecipes = recs.discover
                storage = db.getStorageMetrics()
                showToast("Imported recipe: \(rec.title)")
            case .savedMeals(let meals):
                let count = db.importSavedMeals(meals)
                reloadMacroState()
                storage = db.getStorageMetrics()
                showToast("Imported \(count) saved meal\(count == 1 ? "" : "s")")
            case .macrosBundle(let targets, let logs, let meals):
                db.importMacrosBundle(targets: targets, logs: logs, savedMeals: meals)
                reloadMacroState()
                storage = db.getStorageMetrics()
                showToast("Imported macros & saved meals")
            }
            LedgerHaptics.heavy()
            triggerInkWrite()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func wipeAllUserData() {
        LedgerHaptics.heavy()
        db.wipeAllUserData()
        keychain.wipeAllAICredentials()
        db.setSetting("roast_mode_enabled", value: "0")
        db.setSetting("roast_audience", value: RoastAudience.unisex.rawValue)
        db.setSetting("roast_notifications_enabled", value: "0")
        roastEngine.resetModerationState()
        notifications.cancelAllRoastNotifications()
        activeRoastBanner = nil
        lastPingResult = nil
        bootstrap()
        triggerInkWrite()
        showToast("All personal ledger data erased")
    }

    func sweepClutter() {
        let res = db.runStorageJanitor(aggressive: true)
        let recs = db.listRecipes()
        savedRecipes = recs.saved
        discoverRecipes = recs.discover
        storage = db.getStorageMetrics()
        LedgerHaptics.heavy()
        triggerInkWrite()
        showToast("Swept \(res.deletedRecipes) unsaved · Freed \(formatByteCount(res.reclaimedBytes))")
    }

    func setWeightUnit(_ unit: String) {
        LedgerHaptics.medium()
        db.setSetting("weight_unit", value: unit)
        storage = db.getStorageMetrics()
        weightLogs = db.listWeightLogs(displayUnit: unit)
        showToast("Unit set to \(unit.uppercased())")
    }

    func mediaURL(for recipe: Recipe) -> URL? {
        db.resolveMediaURL(imagePath: recipe.imagePath)
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    // MARK: - Roast Commentary & Moderation Wiring

    func setRoastModeEnabled(_ enabled: Bool) {
        LedgerHaptics.medium()
        roastModeEnabled = enabled
        db.setSetting("roast_mode_enabled", value: enabled ? "1" : "0")
        if !enabled {
            dismissRoastBanner()
            notifications.cancelAllRoastNotifications()
            showToast("Roast Mode off")
        } else {
            showToast("Unfiltered Commentary active")
        }
    }

    func setRoastAudience(_ audience: RoastAudience) {
        LedgerHaptics.light()
        roastAudience = audience
        db.setSetting("roast_audience", value: audience.rawValue)
    }

    func setRoastNotificationsEnabled(_ enabled: Bool) async {
        LedgerHaptics.medium()
        if enabled {
            let granted = await notifications.requestPermission()
            if granted {
                roastNotificationsEnabled = true
                db.setSetting("roast_notifications_enabled", value: "1")
                showToast("Roast notifications enabled")
            } else {
                roastNotificationsEnabled = false
                db.setSetting("roast_notifications_enabled", value: "0")
                showToast("Enable notifications for Gristle in iOS Settings")
            }
        } else {
            roastNotificationsEnabled = false
            db.setSetting("roast_notifications_enabled", value: "0")
            notifications.cancelAllRoastNotifications()
            showToast("Roast notifications off")
        }
    }

    func previewRoastBanner() {
        LedgerHaptics.light()
        let text = roastEngine.samplePreviewQuip(audience: roastAudience)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            activeRoastBanner = ActiveRoastBanner(text: text, domain: .macros, cycles: 3)
        }
    }

    func dismissRoastBanner(id: UUID? = nil) {
        if let id, activeRoastBanner?.id != id { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            activeRoastBanner = nil
        }
    }

    func verifyPromptSuffix(for event: RoastVerifyEvent) -> String? {
        guard roastModeEnabled else { return nil }

        let evaluated: (channel: RoastChannel, text: String)?
        switch event {
        case .logMeal(let name, let portion, let baseKcal, let scaledKcal, let scaledSugarG, let scaledSodiumMg, let scaledCholMg):
            let targets = macroTargets
            let current = dailyMacros
            let projectedKcal = current.kcal + scaledKcal
            let projectedSugar = current.sugarG + scaledSugarG
            let projectedSodium = current.sodiumMg + scaledSodiumMg
            let projectedChol = current.cholesterolMg + scaledCholMg

            let isMassiveFull = portion == .full && (scaledKcal >= 1000 || Double(scaledKcal) >= Double(max(1, targets.kcal)) * 0.55)
            let isFullOvershoot = portion == .full && projectedKcal > targets.kcal && scaledKcal >= 250

            if isMassiveFull {
                evaluated = roastEngine.evaluate(
                    trigger: .mealMassiveSingle,
                    domain: .macros,
                    severity: .high,
                    preferredChannel: .verify,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["meal": name, "kcal": "\(scaledKcal)"]
                )
            } else if isFullOvershoot {
                evaluated = roastEngine.evaluate(
                    trigger: .mealFullOvershoot,
                    domain: .macros,
                    severity: .medium,
                    preferredChannel: .verify,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["meal": name, "kcal": "\(scaledKcal)"]
                )
            } else if Double(projectedSugar) > Double(max(1, targets.sugarG)) * 1.10 && scaledSugarG > 0 {
                evaluated = roastEngine.evaluate(
                    trigger: .sugarSpike,
                    domain: .macros,
                    severity: .medium,
                    preferredChannel: .verify,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["meal": name]
                )
            } else if Double(projectedSodium) > Double(max(1, targets.sodiumMg)) * 1.10 && scaledSodiumMg > 0 {
                evaluated = roastEngine.evaluate(
                    trigger: .sodiumSpike,
                    domain: .macros,
                    severity: .medium,
                    preferredChannel: .verify,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["meal": name]
                )
            } else if Double(projectedChol) > Double(max(1, targets.cholesterolMg)) * 1.10 && scaledCholMg > 0 {
                evaluated = roastEngine.evaluate(
                    trigger: .cholesterolSpike,
                    domain: .macros,
                    severity: .medium,
                    preferredChannel: .verify,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["meal": name]
                )
            } else if portion == .quarter && baseKcal >= 600 {
                evaluated = roastEngine.evaluate(
                    trigger: .mealGuiltDeleteOrTiny,
                    domain: .macros,
                    severity: .low,
                    preferredChannel: .verify,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["meal": name]
                )
            } else {
                evaluated = nil
            }

        case .deleteTodayMeal(let name):
            evaluated = roastEngine.evaluate(
                trigger: .mealGuiltDeleteOrTiny,
                domain: .macros,
                severity: .low,
                preferredChannel: .verify,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": name]
            )

        case .removeWorkoutItem(let name):
            evaluated = roastEngine.evaluate(
                trigger: .workoutSkipOrRemove,
                domain: .workouts,
                severity: .medium,
                preferredChannel: .verify,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["exercise": name]
            )
        }

        guard let result = evaluated else { return nil }
        return "\n\n— \"\(result.text)\""
    }

    private func evaluateLoadInRoasts() {
        guard roastModeEnabled else { return }
        let targets = macroTargets
        let streakChecks: [(MacroMetric, Int, String)] = [
            (.sugar, targets.sugarG, "sugar"),
            (.sodium, targets.sodiumMg, "sodium"),
            (.cholesterol, targets.cholesterolMg, "cholesterol"),
            (.kcal, targets.kcal, "calories"),
        ]
        for (metric, limit, label) in streakChecks {
            let streak = db.consecutiveDaysOverLimit(metric: metric, limit: limit, endingAt: todayDate)
            if streak >= 2 {
                if let hit = roastEngine.evaluate(
                    trigger: .nutrientStreak,
                    domain: .macros,
                    severity: .high,
                    preferredChannel: .banner,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["nutrient": label]
                ) {
                    dispatchRoastResult(hit, notifId: "nutrient_streak_\(metric.rawValue)", title: "Gristle · \(label.capitalized) Alert")
                    return
                }
            }
        }

        if let gap = db.daysSinceLastCompletedWorkout(asOf: todayDate), gap >= 5 {
            if let hit = roastEngine.evaluate(
                trigger: .workoutHiatus,
                domain: .workouts,
                severity: .high,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["days": "\(gap)"]
            ) {
                dispatchRoastResult(hit, notifId: "workout_hiatus", title: "Gristle · Missing in Action")
            }
        }

        if roastNotificationsEnabled,
           let gap = db.daysSinceLastCompletedWorkout(asOf: todayDate),
           gap >= 4 {
            if let notifText = roastEngine.evaluate(
                trigger: .workoutHiatus,
                domain: .workouts,
                severity: .high,
                preferredChannel: .notification,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["days": "\(gap + 1)"]
            ) {
                notifications.scheduleRoastNotification(
                    id: "workout_hiatus",
                    title: "Gristle · Still Alive?",
                    body: notifText.text,
                    delaySeconds: 18 * 3600
                )
            }
        }
    }

    private func evaluatePostMealRoasts(
        mealName: String,
        baseKcal: Int,
        loggedKcal: Int,
        portion: MealPortionEaten,
        dateISO: String
    ) {
        guard roastModeEnabled, dateISO == todayDate else { return }

        let totals = dailyMacros
        let targets = macroTargets

        // 1. Multi-day nutrient streaks
        let streakChecks: [(MacroMetric, Int, String)] = [
            (.sugar, targets.sugarG, "sugar"),
            (.sodium, targets.sodiumMg, "sodium"),
            (.cholesterol, targets.cholesterolMg, "cholesterol"),
            (.kcal, targets.kcal, "calories"),
        ]
        for (metric, limit, label) in streakChecks {
            let streak = db.consecutiveDaysOverLimit(metric: metric, limit: limit, endingAt: dateISO)
            if streak >= 2 {
                if let hit = roastEngine.evaluate(
                    trigger: .nutrientStreak,
                    domain: .macros,
                    severity: .high,
                    preferredChannel: .banner,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["nutrient": label, "meal": mealName]
                ) {
                    dispatchRoastResult(hit, notifId: "nutrient_streak_\(metric.rawValue)", title: "Gristle · \(label.capitalized) Streak")
                    return
                }
            }
        }

        // 2. Massive single full meal
        if portion == .full && (loggedKcal >= 1000 || Double(loggedKcal) >= Double(max(1, targets.kcal)) * 0.55) {
            if let hit = roastEngine.evaluate(
                trigger: .mealMassiveSingle,
                domain: .macros,
                severity: .high,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName, "kcal": "\(loggedKcal)"]
            ) {
                dispatchRoastResult(hit, notifId: "meal_massive", title: "Gristle · Portion Check", delaySeconds: 900)
                return
            }
        }

        // 3. Full portion pushing daily kcal over goal
        if portion == .full && totals.kcal > targets.kcal && loggedKcal >= 250 {
            if let hit = roastEngine.evaluate(
                trigger: .mealFullOvershoot,
                domain: .macros,
                severity: .medium,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName, "kcal": "\(loggedKcal)"]
            ) {
                dispatchRoastResult(hit, notifId: "meal_overshoot", title: "Gristle · Calorie Cap")
                return
            }
        }

        // 4. Single-day upper limit spikes (> 110%)
        if Double(totals.sugarG) > Double(max(1, targets.sugarG)) * 1.10 {
            if let hit = roastEngine.evaluate(
                trigger: .sugarSpike,
                domain: .macros,
                severity: .medium,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName]
            ) {
                dispatchRoastResult(hit, notifId: "sugar_spike", title: "Gristle · Sugar Alert")
                return
            }
        }

        if Double(totals.sodiumMg) > Double(max(1, targets.sodiumMg)) * 1.10 {
            if let hit = roastEngine.evaluate(
                trigger: .sodiumSpike,
                domain: .macros,
                severity: .medium,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName]
            ) {
                dispatchRoastResult(hit, notifId: "sodium_spike", title: "Gristle · Sodium Alert")
                return
            }
        }

        if Double(totals.cholesterolMg) > Double(max(1, targets.cholesterolMg)) * 1.10 {
            if let hit = roastEngine.evaluate(
                trigger: .cholesterolSpike,
                domain: .macros,
                severity: .medium,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName]
            ) {
                dispatchRoastResult(hit, notifId: "cholesterol_spike", title: "Gristle · Cholesterol Alert")
                return
            }
        }

        // 5. High calories, starving protein
        if Double(totals.kcal) >= Double(max(1, targets.kcal)) * 0.80
            && Double(totals.proteinG) < Double(max(1, targets.proteinG)) * 0.50 {
            if let hit = roastEngine.evaluate(
                trigger: .proteinDeficitHighCal,
                domain: .macros,
                severity: .low,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName]
            ) {
                dispatchRoastResult(hit, notifId: "protein_deficit", title: "Gristle · Protein Check")
                return
            }
        }

        // 6. Tiny 1/4 log on a huge plate
        if portion == .quarter && baseKcal >= 600 {
            if let hit = roastEngine.evaluate(
                trigger: .mealGuiltDeleteOrTiny,
                domain: .macros,
                severity: .low,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["meal": mealName]
            ) {
                dispatchRoastResult(hit, notifId: "meal_tiny", title: "Gristle · Portion Check")
            }
        }
    }

    private func evaluatePostWorkoutSetRoasts(exerciseId: String, exerciseName: String, loggedWeight: Double) {
        notifications.cancelWorkoutHiatusNotifications()
        guard roastModeEnabled, selectedDate == todayDate else { return }

        // 1. Full routine crushed
        if let wk = workout, wk.totalExercises > 0, wk.completedExercises == wk.totalExercises {
            if let hit = roastEngine.evaluate(
                trigger: .workoutSessionCrushed,
                domain: .workouts,
                severity: .medium,
                preferredChannel: .banner,
                audience: roastAudience,
                enabled: roastModeEnabled,
                notificationsEnabled: roastNotificationsEnabled,
                tokens: ["exercise": exerciseName]
            ) {
                dispatchRoastResult(hit, notifId: "workout_crushed", title: "Gristle · Session Done")
                return
            }
        }

        // 2. Regression vs trendline
        if let exItem = workout?.exercises.first(where: { $0.id == exerciseId }) {
            if exItem.progression.status == .no && exItem.progression.deltaPct <= -5.0 {
                if let hit = roastEngine.evaluate(
                    trigger: .workoutRegression,
                    domain: .workouts,
                    severity: .medium,
                    preferredChannel: .banner,
                    audience: roastAudience,
                    enabled: roastModeEnabled,
                    notificationsEnabled: roastNotificationsEnabled,
                    tokens: ["exercise": exerciseName]
                ) {
                    dispatchRoastResult(hit, notifId: "workout_regression", title: "Gristle · Volume Dip")
                    return
                }
            }

            // 3. Ego lift or sandbag vs previous session max weight
            if exItem.trackingType == "weighted", loggedWeight > 0,
               let prevMax = db.previousSessionMaxWeight(exerciseId: exerciseId, beforeDate: selectedDate),
               prevMax > 0 {
                let ratio = loggedWeight / prevMax
                if ratio >= 1.30 || ratio <= 0.65 {
                    if let hit = roastEngine.evaluate(
                        trigger: .workoutEgoOrSandbag,
                        domain: .workouts,
                        severity: .low,
                        preferredChannel: .banner,
                        audience: roastAudience,
                        enabled: roastModeEnabled,
                        notificationsEnabled: roastNotificationsEnabled,
                        tokens: ["exercise": exerciseName]
                    ) {
                        dispatchRoastResult(hit, notifId: "workout_swing", title: "Gristle · Weight Check")
                        return
                    }
                }
            }
        }
    }

    private func triggerSimpleWorkoutSkipRoast() {
        guard roastModeEnabled else { return }
        if let hit = roastEngine.evaluate(
            trigger: .workoutSkipOrRemove,
            domain: .workouts,
            severity: .medium,
            preferredChannel: .banner,
            audience: roastAudience,
            enabled: roastModeEnabled,
            notificationsEnabled: roastNotificationsEnabled,
            tokens: [:]
        ) {
            dispatchRoastResult(hit, notifId: "workout_skip", title: "Gristle · Workout Skip")
        }
    }

    private func dispatchRoastResult(
        _ result: (channel: RoastChannel, text: String),
        notifId: String,
        title: String,
        delaySeconds: TimeInterval = 60
    ) {
        switch result.channel {
        case .banner, .verify:
            let domain: RoastDomain = notifId.hasPrefix("workout") ? .workouts : .macros
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                activeRoastBanner = ActiveRoastBanner(text: result.text, domain: domain, cycles: 3)
            }
        case .notification:
            notifications.scheduleRoastNotification(
                id: notifId,
                title: title,
                body: result.text,
                delaySeconds: delaySeconds
            )
        }
    }
}

// MARK: - Diet & Macros Pillar View
//
// Daily nutrition tracker displaying calorie and macronutrient progress alongside U.S. FDA Daily Value
// upper limits (Sodium 2,300 mg, Sugar 50 g, Cholesterol 300 mg), customizable targets, saved-recipe
// quick-logging, optional BYO-AI meal estimation, and multi-day nutrient trend charts.

import PhotosUI
import SwiftUI
import UIKit

struct MacrosView: View {
    @EnvironmentObject var store: LedgerStore

    @State private var showTargetEditor: Bool = false
    @State private var targetKcalDraft: String = ""
    @State private var targetPDraft: String = ""
    @State private var targetCDraft: String = ""
    @State private var targetFDraft: String = ""
    @State private var targetSodiumDraft: String = ""
    @State private var targetSugarDraft: String = ""
    @State private var targetCholesterolDraft: String = ""

    @State private var showManualAdd: Bool = false
    @State private var showPreviousPicker: Bool = false
    @State private var showRecipePicker: Bool = false
    @State private var showAIEstimator: Bool = false
    @State private var showMacroTrends: Bool = false
    @State private var showMedicalSources: Bool = false
    @State private var pendingConfirm: PendingActionConfirmation? = nil
    @State private var missingAIFeatureName: String? = nil

    @State private var previousSearch: String = ""
    @State private var previousSlotFilter: String = "All"
    @State private var saveAsPreviousMeal: Bool = true

    @State private var foodName: String = ""
    @State private var mealSlot: String = "Lunch"
    @State private var kcalText: String = ""
    @State private var proteinText: String = ""
    @State private var carbsText: String = ""
    @State private var fatText: String = ""
    @State private var sodiumText: String = ""
    @State private var sugarText: String = ""
    @State private var cholesterolText: String = ""
    @State private var notesText: String = ""
    @State private var portionEaten: MealPortionEaten = .full
    @State private var previousPortionEaten: MealPortionEaten = .full
    @State private var recipePortionEaten: MealPortionEaten = .full

    @State private var aiDescription: String = ""
    @State private var aiMealPhotoData: Data? = nil
    @State private var aiPhotoPickerItem: PhotosPickerItem? = nil
    @State private var showAIMealCamera: Bool = false

    private let mealSlots = ["Breakfast", "Lunch", "Dinner", "Snacks"]

    private var dateLabel: String {
        let isToday = store.macroDate == store.todayDate
        let short = DatabaseManager.mediumDateLabel(store.macroDate).uppercased()
        return isToday ? "TODAY · \(short)" : short
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                    .inkWritten(index: 0, epoch: store.inkWriteEpoch)

                summaryCard
                    .inkWritten(index: 1, epoch: store.inkWriteEpoch)

                if showTargetEditor {
                    targetEditorPanel
                }

                quickLogButtons
                    .inkWritten(index: 2, epoch: store.inkWriteEpoch)

                if showManualAdd {
                    manualLogPanel
                }

                if showPreviousPicker {
                    previousMealsPanel
                }

                if showRecipePicker {
                    recipeQuickPickPanel
                }

                if showAIEstimator {
                    aiEstimatorPanel
                }

                loggedMealsSection
                    .inkWritten(index: 3, epoch: store.inkWriteEpoch)

                sourcesFooterCard
                    .inkWritten(index: 4, epoch: store.inkWriteEpoch)
            }
            .padding(.top, 6)
            .padding(.bottom, 56)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showMacroTrends) {
            MacroTrendsSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showMedicalSources) {
            MedicalSourcesSheet()
        }
        .onChange(of: aiPhotoPickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let raw = try? await newItem.loadTransferable(type: Data.self),
                   let compressed = DatabaseManager.compressAIVisionJPEG(raw) {
                    aiMealPhotoData = compressed
                }
                aiPhotoPickerItem = nil
            }
        }
        .fullScreenCover(isPresented: $showAIMealCamera) {
            ZStack {
                Color.black.ignoresSafeArea()
                CameraImagePicker { image in
                    if let raw = image.jpegData(compressionQuality: 0.88),
                       let compressed = DatabaseManager.compressAIVisionJPEG(raw) {
                        aiMealPhotoData = compressed
                    }
                }
                .ignoresSafeArea()
            }
        }
        .actionConfirmationAlert($pendingConfirm)
        .aiCredentialRequiredAlert(featureName: $missingAIFeatureName) {
            store.selectPillar(.vault)
        }
    }

    // MARK: - Header & Summary

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            SectionHeaderView(
                title: "Diet & Macros",
                subtitle: dateLabel
            )

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    store.shiftMacroDate(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(WarmIconButtonStyle())

                Button("Today") {
                    store.selectMacroDate(store.todayDate)
                }
                .buttonStyle(WarmActionButtonStyle(isActive: store.macroDate == store.todayDate))

                Button {
                    store.shiftMacroDate(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(WarmIconButtonStyle())
            }
        }
    }

    private var summaryCard: some View {
        let d = store.dailyMacros
        let t = store.macroTargets

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 6) {
                SectionHeaderView(
                    title: "Daily Totals",
                    subtitle: "\(d.kcal) / \(t.kcal) KCAL GOAL"
                )
                .lineLimit(1)
                .minimumScaleFactor(0.7)

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button {
                        LedgerHaptics.light()
                        showMacroTrends = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Trends")
                        }
                    }
                    .buttonStyle(WarmActionButtonStyle(isActive: false))
                    .fixedSize(horizontal: true, vertical: false)

                    Button(showTargetEditor ? "Close" : "Targets") {
                        LedgerHaptics.light()
                        if !showTargetEditor {
                            loadTargetDrafts(from: t)
                        }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showTargetEditor.toggle()
                        }
                    }
                    .buttonStyle(WarmActionButtonStyle(isActive: showTargetEditor))
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            macroBar(
                label: "Calories",
                current: d.kcal,
                target: t.kcal,
                unit: "kcal",
                tint: LedgerColor.warmTerracotta,
                isLimit: false
            )

            macroBar(
                label: "Protein",
                current: d.proteinG,
                target: t.proteinG,
                unit: "g",
                tint: LedgerColor.verifiedSage,
                isLimit: false
            )

            macroBar(
                label: "Carbs",
                current: d.carbsG,
                target: t.carbsG,
                unit: "g",
                tint: LedgerColor.warmAmber,
                isLimit: false
            )

            macroBar(
                label: "Fat",
                current: d.fatG,
                target: t.fatG,
                unit: "g",
                tint: LedgerColor.inkPrimary,
                isLimit: false
            )

            Divider().opacity(0.26)

            macroBar(
                label: "Sodium",
                current: d.sodiumMg,
                target: t.sodiumMg,
                unit: "mg",
                tint: LedgerColor.phaseOvulatory,
                isLimit: true
            )

            macroBar(
                label: "Sugar",
                current: d.sugarG,
                target: t.sugarG,
                unit: "g",
                tint: LedgerColor.cycleRose,
                isLimit: true
            )

            macroBar(
                label: "Cholesterol",
                current: d.cholesterolMg,
                target: t.cholesterolMg,
                unit: "mg",
                tint: LedgerColor.phaseLuteal,
                isLimit: true
            )
        }
        .softPanel()
    }

    private func loadTargetDrafts(from t: MacroTargets) {
        targetKcalDraft = "\(t.kcal)"
        targetPDraft = "\(t.proteinG)"
        targetCDraft = "\(t.carbsG)"
        targetFDraft = "\(t.fatG)"
        targetSodiumDraft = "\(t.sodiumMg)"
        targetSugarDraft = "\(t.sugarG)"
        targetCholesterolDraft = "\(t.cholesterolMg)"
    }

    private var targetEditorPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeaderView(
                    title: "Daily Targets",
                    subtitle: "CUSTOMIZE GOALS & UPPER LIMITS"
                )
                Spacer()
                Button("FDA Defaults") {
                    LedgerHaptics.light()
                    loadTargetDrafts(from: .default)
                }
                .buttonStyle(WarmActionButtonStyle(isActive: false))
            }

            HStack(spacing: 8) {
                numericField(title: "KCAL", text: $targetKcalDraft)
                numericField(title: "PROTEIN (G)", text: $targetPDraft)
                numericField(title: "CARBS (G)", text: $targetCDraft)
                numericField(title: "FAT (G)", text: $targetFDraft)
            }

            HStack(spacing: 8) {
                numericField(title: "SODIUM (MG)", text: $targetSodiumDraft)
                numericField(title: "SUGAR (G)", text: $targetSugarDraft)
                numericField(title: "CHOLEST (MG)", text: $targetCholesterolDraft)
            }

            Button("Save Targets") {
                let fallback = MacroTargets.default
                let targets = MacroTargets(
                    kcal: max(600, Int(targetKcalDraft) ?? fallback.kcal),
                    proteinG: max(20, Int(targetPDraft) ?? fallback.proteinG),
                    carbsG: max(20, Int(targetCDraft) ?? fallback.carbsG),
                    fatG: max(15, Int(targetFDraft) ?? fallback.fatG),
                    sodiumMg: max(500, Int(targetSodiumDraft) ?? fallback.sodiumMg),
                    sugarG: max(5, Int(targetSugarDraft) ?? fallback.sugarG),
                    cholesterolMg: max(50, Int(targetCholesterolDraft) ?? fallback.cholesterolMg)
                )
                store.updateMacroTargets(targets)
                dismissLedgerKeyboard()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showTargetEditor = false
                }
            }
            .buttonStyle(PrimaryActionButtonStyle(fullWidth: true))
        }
        .softPanel()
    }

    // MARK: - Quick Log Controls

    private var quickLogButtons: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            Button("+ Log Meal") {
                LedgerHaptics.light()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showManualAdd.toggle()
                    if showManualAdd {
                        showPreviousPicker = false
                        showRecipePicker = false
                        showAIEstimator = false
                    }
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: showManualAdd, fullWidth: true))

            Button(store.savedMeals.isEmpty ? "Previous" : "Previous (\(store.savedMeals.count))") {
                LedgerHaptics.light()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showPreviousPicker.toggle()
                    if showPreviousPicker {
                        showManualAdd = false
                        showRecipePicker = false
                        showAIEstimator = false
                    }
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: showPreviousPicker, fullWidth: true))

            Button("From Recipes") {
                LedgerHaptics.light()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showRecipePicker.toggle()
                    if showRecipePicker {
                        showManualAdd = false
                        showPreviousPicker = false
                        showAIEstimator = false
                    }
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: showRecipePicker, fullWidth: true))

            Button("AI Estimate") {
                LedgerHaptics.light()
                guard store.hasConfiguredAICredential else {
                    missingAIFeatureName = "AI Meal Estimator"
                    return
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    showAIEstimator.toggle()
                    if showAIEstimator {
                        showManualAdd = false
                        showPreviousPicker = false
                        showRecipePicker = false
                    } else {
                        aiMealPhotoData = nil
                    }
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: showAIEstimator, fullWidth: true))
        }
    }

    private var manualLogPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeaderView(
                title: "Log Food or Meal",
                subtitle: "ADD TO \(mealSlot.uppercased())"
            )

            // 2x2 grid keeps "BREAKFAST" untruncated on narrow viewports.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(mealSlots, id: \.self) { slot in
                    Button(slot) {
                        LedgerHaptics.light()
                        mealSlot = slot
                    }
                    .buttonStyle(WarmActionButtonStyle(isActive: mealSlot == slot, fullWidth: true))
                }
            }

            TextField("Meal or food name...", text: $foodName)
                .font(LedgerFont.serifMd())
                .foregroundStyle(LedgerColor.inkPrimary)
                .warmRecessedField()

            HStack(spacing: 8) {
                numericField(title: "KCAL", text: $kcalText)
                numericField(title: "PROTEIN (G)", text: $proteinText)
                numericField(title: "CARBS (G)", text: $carbsText)
                numericField(title: "FAT (G)", text: $fatText)
            }

            HStack(spacing: 8) {
                numericField(title: "SODIUM (MG)", text: $sodiumText)
                numericField(title: "SUGAR (G)", text: $sugarText)
                numericField(title: "CHOLEST (MG)", text: $cholesterolText)
            }

            TextField("Optional note (e.g. portion size)...", text: $notesText)
                .font(LedgerFont.serifMd())
                .foregroundStyle(LedgerColor.inkPrimary)
                .warmRecessedField()

            MealPortionPickerRow(selection: $portionEaten)

            if portionEaten != .full, let baseKcal = Int(kcalText), baseKcal > 0 {
                let pVal = Int(proteinText) ?? 0
                let cVal = Int(carbsText) ?? 0
                let fVal = Int(fatText) ?? 0
                Text("LOGGING \(portionEaten.shortLabel): \(portionEaten.scale(baseKcal)) KCAL · \(portionEaten.scale(pVal))G P · \(portionEaten.scale(cVal))G C · \(portionEaten.scale(fVal))G F")
                    .font(LedgerFont.sansSm(semibold: true))
                    .monospacedDigit()
                    .foregroundStyle(LedgerColor.warmTerracotta)
            }

            Button {
                LedgerHaptics.light()
                saveAsPreviousMeal.toggle()
            } label: {
                HStack(spacing: 8) {
                    HandDrawnCheckboxView(isChecked: saveAsPreviousMeal)
                    Text("SAVE TO PREVIOUS MEALS")
                        .font(LedgerFont.sansSm())
                        .tracking(1.0)
                        .foregroundStyle(LedgerColor.inkPrimary)
                }
            }
            .buttonStyle(.plain)

            Button("Save Meal Entry") {
                dismissLedgerKeyboard()
                let clean = foodName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else {
                    store.showToast("Enter a meal or food name")
                    return
                }
                let kcalVal = Int(kcalText) ?? 0
                let pVal = Int(proteinText) ?? 0
                let cVal = Int(carbsText) ?? 0
                let fVal = Int(fatText) ?? 0
                let naVal = Int(sodiumText) ?? 0
                let sugVal = Int(sugarText) ?? 0
                let cholVal = Int(cholesterolText) ?? 0
                let portion = portionEaten
                let scaledKcal = portion.scale(kcalVal)
                let portionDesc = portion == .full ? "" : "\(portion.shortLabel) of "
                let roastNote = store.verifyPromptSuffix(
                    for: .logMeal(
                        name: clean,
                        portion: portion,
                        baseKcal: kcalVal,
                        scaledKcal: scaledKcal,
                        scaledSugarG: portion.scale(sugVal),
                        scaledSodiumMg: portion.scale(naVal),
                        scaledCholesterolMg: portion.scale(cholVal)
                    )
                ) ?? ""
                pendingConfirm = PendingActionConfirmation(
                    title: "Save Meal Entry?",
                    message: "Log \(portionDesc)\"\(clean)\" (\(scaledKcal) kcal) to \(mealSlot) on \(DatabaseManager.mediumDateLabel(store.macroDate))?\(roastNote)",
                    confirmLabel: "Save Entry",
                    isDestructive: false
                ) {
                    store.addMacroEntry(
                        mealSlot: mealSlot,
                        name: clean,
                        portionEaten: portion,
                        kcal: kcalVal,
                        proteinG: pVal,
                        carbsG: cVal,
                        fatG: fVal,
                        sodiumMg: naVal,
                        sugarG: sugVal,
                        cholesterolMg: cholVal,
                        notes: notesText,
                        saveToPrevious: saveAsPreviousMeal
                    )
                    clearManualFields()
                    showManualAdd = false
                }
            }
            .buttonStyle(PrimaryActionButtonStyle(fullWidth: true))
        }
        .softPanel()
    }

    private func clearManualFields() {
        foodName = ""
        kcalText = ""
        proteinText = ""
        carbsText = ""
        fatText = ""
        sodiumText = ""
        sugarText = ""
        cholesterolText = ""
        notesText = ""
        portionEaten = .full
        saveAsPreviousMeal = true
    }

    private var previousMealsPanel: some View {
        let qClean = previousSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = store.savedMeals.filter { meal in
            if previousSlotFilter != "All" && meal.defaultMealSlot.caseInsensitiveCompare(previousSlotFilter) != .orderedSame {
                return false
            }
            if !qClean.isEmpty {
                let hay = "\(meal.name.lowercased()) \(meal.notes.lowercased())"
                if !hay.contains(qClean) { return false }
            }
            return true
        }

        return VStack(alignment: .leading, spacing: 10) {
            SectionHeaderView(
                title: "Previous Meals",
                subtitle: "\(filtered.count) SAVED"
            )

            if store.savedMeals.isEmpty {
                Text("Meals you log manually or via AI are saved here automatically for 1-tap reuse.")
                    .font(LedgerFont.serifMd(italic: true))
                    .foregroundStyle(LedgerColor.inkSecondary)
            } else {
                TextField("Search previous meals...", text: $previousSearch)
                    .font(LedgerFont.serifMd())
                    .foregroundStyle(LedgerColor.inkPrimary)
                    .warmRecessedField()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["All"] + mealSlots, id: \.self) { slot in
                            Button(slot) {
                                LedgerHaptics.light()
                                previousSlotFilter = slot
                            }
                            .buttonStyle(WarmActionButtonStyle(isActive: previousSlotFilter == slot))
                        }
                    }
                }

                if filtered.isEmpty {
                    Text("No saved meals match that filter.")
                        .font(LedgerFont.serifMd(italic: true))
                        .foregroundStyle(LedgerColor.inkSecondary)
                } else {
                    MealPortionPickerRow(selection: $previousPortionEaten)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(filtered.prefix(30)) { meal in
                                HStack(alignment: .center, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(meal.defaultMealSlot.uppercased()) · USED \(meal.useCount)×")
                                            .font(LedgerFont.sansSm())
                                            .tracking(0.8)
                                            .foregroundStyle(LedgerColor.inkSecondary)

                                        Text(meal.name)
                                            .font(LedgerFont.serifMd(semibold: true))
                                            .foregroundStyle(LedgerColor.inkPrimary)
                                            .lineLimit(1)

                                        Text("\(meal.kcal) kcal · \(meal.proteinG)g P · \(meal.carbsG)g C · \(meal.fatG)g F")
                                            .font(LedgerFont.sansSm())
                                            .monospacedDigit()
                                            .foregroundStyle(LedgerColor.inkSecondary)
                                            .lineLimit(1)

                                        if meal.sodiumMg > 0 || meal.sugarG > 0 || meal.cholesterolMg > 0 {
                                            Text("Na \(meal.sodiumMg)mg · Sugar \(meal.sugarG)g · Chol \(meal.cholesterolMg)mg")
                                                .font(LedgerFont.sansSm())
                                                .monospacedDigit()
                                                .foregroundStyle(LedgerColor.inkSecondary)
                                                .lineLimit(1)
                                        }

                                        if !meal.notes.isEmpty {
                                            Text(meal.notes)
                                                .font(LedgerFont.serifSmItalic())
                                                .foregroundStyle(LedgerColor.inkSecondary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    HStack(spacing: 5) {
                                        Button("+ Log") {
                                            let portion = previousPortionEaten
                                            let scaledKcal = portion.scale(meal.kcal)
                                            let portionDesc = portion == .full ? "" : "\(portion.shortLabel) of "
                                            let roastNote = store.verifyPromptSuffix(
                                                for: .logMeal(
                                                    name: meal.name,
                                                    portion: portion,
                                                    baseKcal: meal.kcal,
                                                    scaledKcal: scaledKcal,
                                                    scaledSugarG: portion.scale(meal.sugarG),
                                                    scaledSodiumMg: portion.scale(meal.sodiumMg),
                                                    scaledCholesterolMg: portion.scale(meal.cholesterolMg)
                                                )
                                            ) ?? ""
                                            pendingConfirm = PendingActionConfirmation(
                                                title: "Log Previous Meal?",
                                                message: "Add \(portionDesc)\"\(meal.name)\" (\(scaledKcal) kcal) to \(meal.defaultMealSlot) on \(DatabaseManager.mediumDateLabel(store.macroDate))?\(roastNote)",
                                                confirmLabel: "Log Meal",
                                                isDestructive: false
                                            ) {
                                                store.logSavedMeal(meal, servings: portion.rawValue)
                                            }
                                        }
                                        .buttonStyle(PrimaryActionButtonStyle())

                                        Button("Edit") {
                                            LedgerHaptics.light()
                                            loadManualFields(from: meal)
                                        }
                                        .buttonStyle(WarmActionButtonStyle())

                                        Button {
                                            pendingConfirm = PendingActionConfirmation(
                                                title: "Remove Previous Meal?",
                                                message: "Remove \"\(meal.name)\" from your saved Previous Meals list? Any past daily macro logs stay intact.",
                                                confirmLabel: "Remove",
                                                isDestructive: true
                                            ) {
                                                store.deleteSavedMeal(meal.id)
                                            }
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 12))
                                                .foregroundStyle(LedgerColor.inkSecondary)
                                        }
                                        .buttonStyle(WarmIconButtonStyle())
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }
            }
        }
        .softPanel()
    }

    private func loadManualFields(from meal: SavedMeal) {
        foodName = meal.name
        mealSlot = mealSlots.contains(meal.defaultMealSlot) ? meal.defaultMealSlot : "Lunch"
        kcalText = "\(meal.kcal)"
        proteinText = "\(meal.proteinG)"
        carbsText = "\(meal.carbsG)"
        fatText = "\(meal.fatG)"
        sodiumText = "\(meal.sodiumMg)"
        sugarText = "\(meal.sugarG)"
        cholesterolText = "\(meal.cholesterolMg)"
        notesText = meal.notes
        portionEaten = .full
        saveAsPreviousMeal = true
        withAnimation(.easeInOut(duration: 0.2)) {
            showPreviousPicker = false
            showManualAdd = true
        }
    }

    private var recipeQuickPickPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeaderView(
                title: "Saved Recipes",
                subtitle: "\(store.savedRecipes.count) AVAILABLE"
            )

            if store.savedRecipes.isEmpty {
                Text("Save a recipe from the Recipes tab first to log it in one tap.")
                    .font(LedgerFont.serifMd(italic: true))
                    .foregroundStyle(LedgerColor.inkSecondary)
            } else {
                MealPortionPickerRow(selection: $recipePortionEaten)

                ForEach(store.savedRecipes.prefix(12)) { rec in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rec.title)
                                .font(LedgerFont.serifMd(semibold: true))
                                .foregroundStyle(LedgerColor.inkPrimary)
                                .lineLimit(1)

                            Text("\(rec.kcal) kcal · \(rec.proteinG)g P · \(rec.carbsG)g C · \(rec.fatG)g F")
                                .font(LedgerFont.sansSm())
                                .foregroundStyle(LedgerColor.inkSecondary)
                                .lineLimit(1)

                            if rec.sodiumMg > 0 || rec.sugarG > 0 || rec.cholesterolMg > 0 {
                                Text("Na \(rec.sodiumMg)mg · Sugar \(rec.sugarG)g · Chol \(rec.cholesterolMg)mg")
                                    .font(LedgerFont.sansSm())
                                    .foregroundStyle(LedgerColor.inkSecondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Button(recipePortionEaten == .full ? "+ Log" : "+ Log \(recipePortionEaten.shortLabel)") {
                            let portion = recipePortionEaten
                            let scaledKcal = portion.scale(rec.kcal)
                            let roastNote = store.verifyPromptSuffix(
                                for: .logMeal(
                                    name: rec.title,
                                    portion: portion,
                                    baseKcal: rec.kcal,
                                    scaledKcal: scaledKcal,
                                    scaledSugarG: portion.scale(rec.sugarG),
                                    scaledSodiumMg: portion.scale(rec.sodiumMg),
                                    scaledCholesterolMg: portion.scale(rec.cholesterolMg)
                                )
                            ) ?? ""
                            pendingConfirm = PendingActionConfirmation(
                                title: "Log Saved Recipe?",
                                message: "Add \(portion.shortLabel) of \"\(rec.title)\" (\(scaledKcal) kcal) to \(DatabaseManager.mediumDateLabel(store.macroDate))?\(roastNote)",
                                confirmLabel: "Log Meal",
                                isDestructive: false
                            ) {
                                store.logRecipeToMacros(rec, servings: portion.rawValue)
                            }
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .softPanel()
    }

    private var aiEstimatorPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeaderView(
                title: "AI Meal Estimator",
                subtitle: "POWERED BY YOUR \(store.activeAIProvider.shortLabel) KEY"
            )

            TextField("Describe meal & details (e.g. dressing, fillings, brand)...", text: $aiDescription, axis: .vertical)
                .lineLimit(2...4)
                .font(LedgerFont.serifMd())
                .foregroundStyle(LedgerColor.inkPrimary)
                .warmRecessedField()

            if let data = aiMealPhotoData, let uiImg = UIImage(data: data) {
                HStack(spacing: 10) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("PHOTO ATTACHED")
                            .font(LedgerFont.sansSm(semibold: true))
                            .tracking(0.9)
                            .foregroundStyle(LedgerColor.inkPrimary)
                        Text("Used for volumetric context only (not saved to disk).")
                            .font(LedgerFont.serifSmItalic())
                            .foregroundStyle(LedgerColor.inkSecondary)
                    }

                    Spacer()

                    Button("Clear") {
                        LedgerHaptics.light()
                        aiMealPhotoData = nil
                    }
                    .buttonStyle(WarmActionButtonStyle(isActive: false))
                }
            }

            HStack(spacing: 8) {
                Button {
                    LedgerHaptics.light()
                    showAIMealCamera = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "camera")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Camera")
                    }
                }
                .buttonStyle(WarmActionButtonStyle(isActive: false, fullWidth: true))
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                .opacity(UIImagePickerController.isSourceTypeAvailable(.camera) ? 1.0 : 0.42)

                PhotosPicker(selection: $aiPhotoPickerItem, matching: .images) {
                    HStack(spacing: 5) {
                        Image(systemName: "photo")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Photo Library")
                    }
                    .uniformSecondaryButtonChrome(disabled: false, fullWidth: true)
                }
            }

            Button(store.isEstimatingMacros ? "Working…" : "Estimate Nutrition") {
                dismissLedgerKeyboard()
                guard store.hasConfiguredAICredential else {
                    missingAIFeatureName = "AI Meal Estimator"
                    return
                }
                let cleanDesc = aiDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                let attachedPhoto = aiMealPhotoData
                guard !cleanDesc.isEmpty || attachedPhoto != nil else {
                    store.showToast("Describe your meal or attach a photo")
                    return
                }
                let payloadNote: String = {
                    if attachedPhoto != nil && !cleanDesc.isEmpty {
                        return "Sends your meal photo and description to \(store.activeAIProvider.displayName) for volumetric calorie and macro estimation."
                    } else if attachedPhoto != nil {
                        return "Sends your meal photo to \(store.activeAIProvider.displayName) for volumetric calorie and macro estimation."
                    } else {
                        return "Sends your meal description to \(store.activeAIProvider.displayName) to estimate calories, macros, sodium, sugar, and cholesterol."
                    }
                }()
                pendingConfirm = PendingActionConfirmation(
                    title: "Estimate Nutrition with \(store.activeAIProvider.displayName)?",
                    message: payloadNote,
                    confirmLabel: "Run Estimate",
                    isDestructive: false
                ) {
                    Task {
                        if let est = await store.estimateMealWithAI(description: cleanDesc, imageData: attachedPhoto) {
                            foodName = est.name
                            mealSlot = est.mealSlot
                            kcalText = "\(est.kcal)"
                            proteinText = "\(est.proteinG)"
                            carbsText = "\(est.carbsG)"
                            fatText = "\(est.fatG)"
                            sodiumText = "\(est.sodiumMg)"
                            sugarText = "\(est.sugarG)"
                            cholesterolText = "\(est.cholesterolMg)"
                            notesText = est.notes
                            portionEaten = .full
                            showAIEstimator = false
                            showManualAdd = true
                            aiDescription = ""
                            aiMealPhotoData = nil
                        }
                    }
                }
            }
            .buttonStyle(PrimaryActionButtonStyle(fullWidth: true))
            .disabled(store.isEstimatingMacros)

            if store.isEstimatingMacros {
                InkLoadingQuillView(label: "Estimating nutrition with \(store.activeAIProvider.displayName)…")
            }

            if let err = store.macroAIError, !err.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(err)
                        .font(LedgerFont.sansSm())
                        .foregroundStyle(LedgerColor.errorRust)
                    if err.localizedCaseInsensitiveContains("key") || err.localizedCaseInsensitiveContains("vault") || err.localizedCaseInsensitiveContains("credential") {
                        Button("Open Vault →") {
                            store.selectPillar(.vault)
                        }
                        .buttonStyle(WarmActionButtonStyle(isActive: true))
                    }
                }
            }
        }
        .softPanel()
    }

    // MARK: - Logged Meals List & Sources

    private var loggedMealsSection: some View {
        let entryCount = store.dailyMacros.entries.count
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeaderView(
                title: "Logged Meals",
                subtitle: "\(entryCount) \(entryCount == 1 ? "ENTRY" : "ENTRIES") ON \(DatabaseManager.mediumDateLabel(store.macroDate).uppercased())"
            )

            if store.dailyMacros.entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No meals recorded for this date.")
                        .font(LedgerFont.serifMd(italic: true))
                        .foregroundStyle(LedgerColor.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .softPanel()
            } else {
                ForEach(store.dailyMacros.entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                let portionSuffix: String = {
                                    if let p = MealPortionEaten.fromServings(entry.servings) {
                                        return " · \(p.badgeLabel)"
                                    }
                                    if abs(entry.servings - 1.0) > 0.02 {
                                        return " · \(String(format: "%.2g×", entry.servings))"
                                    }
                                    return ""
                                }()
                                Text("\(entry.mealSlot.uppercased())\(portionSuffix)")
                                    .font(LedgerFont.sansSm())
                                    .tracking(1.0)
                                    .foregroundStyle(LedgerColor.inkSecondary)

                                Text(entry.name)
                                    .font(LedgerFont.serifMd(semibold: true))
                                    .foregroundStyle(LedgerColor.inkPrimary)

                                Text("\(entry.kcal) kcal · \(entry.proteinG)g P · \(entry.carbsG)g C · \(entry.fatG)g F")
                                    .font(LedgerFont.sansSm())
                                    .monospacedDigit()
                                    .foregroundStyle(LedgerColor.inkSecondary)

                                if entry.sodiumMg > 0 || entry.sugarG > 0 || entry.cholesterolMg > 0 {
                                    Text("Sodium \(entry.sodiumMg) mg · Sugar \(entry.sugarG) g · Cholesterol \(entry.cholesterolMg) mg")
                                        .font(LedgerFont.sansSm())
                                        .monospacedDigit()
                                        .foregroundStyle(LedgerColor.inkSecondary)
                                }

                                if !entry.notes.isEmpty {
                                    Text(entry.notes)
                                        .font(LedgerFont.serifMd(italic: true))
                                        .foregroundStyle(LedgerColor.inkSecondary)
                                }
                            }

                            Spacer()

                            Button {
                                let roastNote = entry.logDate == store.todayDate
                                    ? (store.verifyPromptSuffix(for: .deleteTodayMeal(name: entry.name)) ?? "")
                                    : ""
                                pendingConfirm = PendingActionConfirmation(
                                    title: "Delete Meal Entry?",
                                    message: "Remove \"\(entry.name)\" (\(entry.kcal) kcal) from \(DatabaseManager.mediumDateLabel(store.macroDate))?\(roastNote)",
                                    confirmLabel: "Delete",
                                    isDestructive: true
                                ) {
                                    store.deleteMacroEntry(entry.id)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(LedgerColor.inkSecondary)
                            }
                            .buttonStyle(WarmIconButtonStyle())
                        }
                    }
                    .softPanel()
                }
            }
        }
    }

    private var sourcesFooterCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Default limits for sodium (2,300 mg), added sugar (50 g), and cholesterol (300 mg) follow U.S. FDA Daily Value references. Nutrition estimates are informational and not medical advice.")
                .font(LedgerFont.serifMd(italic: true))
                .foregroundStyle(LedgerColor.inkSecondary)

            Button {
                LedgerHaptics.light()
                showMedicalSources = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "book.closed")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Dietary Reference Sources & Disclaimer")
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: false, fullWidth: true))
        }
        .softPanel()
    }

    // MARK: - Subviews

    private func macroBar(
        label: String,
        current: Int,
        target: Int,
        unit: String,
        tint: Color,
        isLimit: Bool
    ) -> some View {
        let safeTarget = max(1, target)
        let ratio = min(1.0, max(0.0, Double(current) / Double(safeTarget)))
        let overLimit = isLimit && current > target
        let barColor = overLimit ? LedgerColor.errorRust : tint

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label.uppercased())
                    .font(LedgerFont.sansSm(semibold: overLimit))
                    .tracking(0.8)
                    .lineLimit(1)
                Spacer()
                Text("\(current) / \(target) \(unit)")
                    .font(LedgerFont.sansSm(semibold: true))
                    .monospacedDigit()
                    .foregroundStyle(overLimit ? LedgerColor.errorRust : LedgerColor.inkPrimary)
            }
            .foregroundStyle(overLimit ? LedgerColor.errorRust : LedgerColor.inkPrimary)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LedgerColor.inkPrimary.opacity(0.13))
                        .frame(height: 6)

                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * ratio), height: 6)
                }
            }
            .frame(height: 6)
        }
    }

    private func numericField(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(LedgerFont.sansSm())
                .foregroundStyle(LedgerColor.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            TextField("0", text: text)
                .keyboardType(.numberPad)
                .font(LedgerFont.sansMd())
                .foregroundStyle(LedgerColor.inkPrimary)
                .warmRecessedField()
        }
        .frame(maxWidth: .infinity)
    }
}

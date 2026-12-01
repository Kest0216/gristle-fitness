// MARK: - AI Run & Token Audit History Sheet
//
// Displays a full on-device ledger of outbound AI API calls and exact token counts (input, output,
// thinking/reasoning, search/tool grounding, cached, and provider-reported totals) grouped by model
// and time window so users can cross-check usage directly against Google AI Studio, OpenAI, or
// Anthropic dashboards.

import SwiftUI
import UIKit

struct AIRunHistorySheet: View {
    @EnvironmentObject var store: LedgerStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedProvider: AIProvider? = nil
    @State private var timeWindow: AIRunTimeWindow = .allTime
    @State private var useUTCTime: Bool = false
    @State private var pendingConfirm: PendingActionConfirmation? = nil

    private static let isoParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoFractionalParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private var activeTimeZone: TimeZone {
        useUTCTime ? (TimeZone(secondsFromGMT: 0) ?? .current) : .current
    }

    private func parseDate(_ iso: String) -> Date? {
        Self.isoParser.date(from: iso) ?? Self.isoFractionalParser.date(from: iso)
    }

    private func formatRunTimestamp(_ iso: String) -> String {
        guard let d = parseDate(iso) else { return iso }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = activeTimeZone
        f.dateFormat = useUTCTime ? "d MMM · HH:mm:ss 'UTC'" : "d MMM · h:mm:ss a"
        return f.string(from: d)
    }

    private var filteredLogs: [AIRunLogEntry] {
        let now = Date()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = activeTimeZone
        let startOfToday = cal.startOfDay(for: now)

        let cutoff: Date? = {
            switch timeWindow {
            case .today:
                return startOfToday
            case .sevenDays:
                return cal.date(byAdding: .day, value: -6, to: startOfToday)
            case .thirtyDays:
                return cal.date(byAdding: .day, value: -29, to: startOfToday)
            case .allTime:
                return nil
            }
        }()

        return store.aiRunLogs.filter { entry in
            if let prov = selectedProvider, entry.provider != prov {
                return false
            }
            if let cutoff {
                guard let d = parseDate(entry.createdAt), d >= cutoff else {
                    return false
                }
            }
            return true
        }
    }

    private struct ModelRollup: Identifiable {
        var id: String { "\(provider.rawValue)::\(model)" }
        let provider: AIProvider
        let model: String
        let runs: Int
        let failedRuns: Int
        let inputTokens: Int
        let outputTokens: Int
        let thinkingTokens: Int
        let toolTokens: Int
        let cachedTokens: Int
        let totalTokens: Int
        let hasTokenTelemetry: Bool
    }

    private var summaryMetrics: (
        totalRuns: Int,
        okRuns: Int,
        errRuns: Int,
        input: Int,
        output: Int,
        thinking: Int,
        tool: Int,
        cached: Int,
        total: Int,
        rollups: [ModelRollup]
    ) {
        let rows = filteredLogs
        var okCount = 0
        var errCount = 0
        var sumIn = 0
        var sumOut = 0
        var sumThink = 0
        var sumTool = 0
        var sumCached = 0
        var sumTotal = 0

        var grouped: [String: [AIRunLogEntry]] = [:]
        for r in rows {
            if r.succeeded { okCount += 1 } else { errCount += 1 }
            sumIn += r.inputTokens
            sumOut += r.outputTokens
            sumThink += r.thinkingTokens
            sumTool += r.toolTokens
            sumCached += r.cachedTokens
            sumTotal += r.totalTokens
            let key = "\(r.provider.rawValue)::\(r.model)"
            grouped[key, default: []].append(r)
        }

        let rollups: [ModelRollup] = grouped.values.compactMap { list -> ModelRollup? in
            guard let first = list.first else { return nil }
            return ModelRollup(
                provider: first.provider,
                model: first.model,
                runs: list.count,
                failedRuns: list.filter { !$0.succeeded }.count,
                inputTokens: list.reduce(0) { $0 + $1.inputTokens },
                outputTokens: list.reduce(0) { $0 + $1.outputTokens },
                thinkingTokens: list.reduce(0) { $0 + $1.thinkingTokens },
                toolTokens: list.reduce(0) { $0 + $1.toolTokens },
                cachedTokens: list.reduce(0) { $0 + $1.cachedTokens },
                totalTokens: list.reduce(0) { $0 + $1.totalTokens },
                hasTokenTelemetry: list.contains(where: \.usageReported)
            )
        }
        .sorted { a, b in
            if a.totalTokens != b.totalTokens { return a.totalTokens > b.totalTokens }
            return a.runs > b.runs
        }

        return (
            rows.count,
            okCount,
            errCount,
            sumIn,
            sumOut,
            sumThink,
            sumTool,
            sumCached,
            sumTotal,
            rollups
        )
    }

    var body: some View {
        ZStack {
            ParchmentBackgroundView()

            VStack(alignment: .leading, spacing: 14) {
                headerBar

                Rectangle()
                    .fill(Color.white.opacity(0.55))
                    .frame(height: 1.2)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        filterControlsSection

                        reconciliationSummarySection

                        if filteredLogs.isEmpty {
                            emptyStatePanel
                        } else {
                            utilityActionsBar

                            VStack(alignment: .leading, spacing: 10) {
                                Text("INDIVIDUAL API RUNS (\(filteredLogs.count))")
                                    .font(LedgerFont.sansSm(semibold: true))
                                    .tracking(1.1)
                                    .foregroundStyle(LedgerColor.inkSecondary)

                                ForEach(filteredLogs) { entry in
                                    runCard(entry)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 32)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 12)
        }
        .actionConfirmationAlert($pendingConfirm)
        .ledgerToastOverlay(store.toastMessage, bottomPadding: 22)
        .onAppear {
            store.reloadAIRunHistory()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            SectionHeaderView(
                title: "API & Token History",
                subtitle: "ON-DEVICE PROVIDER USAGE LEDGER"
            )

            Spacer()

            Button("Done") {
                LedgerHaptics.light()
                dismiss()
            }
            .buttonStyle(PrimaryActionButtonStyle())
        }
    }

    private var filterControlsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button("All Providers") {
                        LedgerHaptics.light()
                        selectedProvider = nil
                    }
                    .buttonStyle(WarmActionButtonStyle(isActive: selectedProvider == nil))

                    ForEach(AIProvider.allCases) { p in
                        Button(p.displayName) {
                            LedgerHaptics.light()
                            selectedProvider = p
                        }
                        .buttonStyle(WarmActionButtonStyle(isActive: selectedProvider == p))
                    }
                }
            }

            HStack(spacing: 6) {
                ForEach(AIRunTimeWindow.allCases) { win in
                    Button(win.rawValue) {
                        LedgerHaptics.light()
                        timeWindow = win
                    }
                    .buttonStyle(WarmActionButtonStyle(isActive: timeWindow == win, fullWidth: true))
                }

                Button(useUTCTime ? "UTC" : "Local") {
                    LedgerHaptics.light()
                    useUTCTime.toggle()
                }
                .buttonStyle(WarmActionButtonStyle(isActive: useUTCTime))
                .accessibilityLabel("Toggle UTC or local day boundary")
            }
        }
    }

    private var reconciliationSummarySection: some View {
        let s = summaryMetrics
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TOTAL BILLED TOKENS")
                        .font(LedgerFont.sansSm(semibold: true))
                        .tracking(1.0)
                        .foregroundStyle(LedgerColor.inkSecondary)
                    Text(formatInt(s.total))
                        .font(LedgerFont.serifLg(bold: true))
                        .monospacedDigit()
                        .foregroundStyle(LedgerColor.inkPrimary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("REQUESTS")
                        .font(LedgerFont.sansSm(semibold: true))
                        .tracking(1.0)
                        .foregroundStyle(LedgerColor.inkSecondary)
                    Text(s.errRuns > 0 ? "\(s.okRuns) OK · \(s.errRuns) ERR" : "\(s.totalRuns) OK")
                        .font(LedgerFont.sansSm(semibold: true))
                        .monospacedDigit()
                        .foregroundStyle(s.errRuns > 0 ? LedgerColor.warmTerracotta : LedgerColor.verifiedSage)
                }
            }

            Divider().opacity(0.25)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8, alignment: .leading),
                    GridItem(.flexible(), spacing: 8, alignment: .leading),
                    GridItem(.flexible(), spacing: 8, alignment: .leading),
                ],
                spacing: 8
            ) {
                tokenStatCell(label: "INPUT", value: s.input)
                tokenStatCell(label: "OUTPUT", value: s.output)
                tokenStatCell(label: "THINKING", value: s.thinking, highlight: s.thinking > 0)
                if s.tool > 0 || s.cached > 0 {
                    tokenStatCell(label: "SEARCH / TOOL", value: s.tool, highlight: s.tool > 0)
                    tokenStatCell(label: "CACHED", value: s.cached)
                }
            }

            if !s.rollups.isEmpty {
                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 6) {
                    Text("BY MODEL")
                        .font(LedgerFont.sansSm(semibold: true))
                        .tracking(1.0)
                        .foregroundStyle(LedgerColor.inkSecondary)

                    ForEach(s.rollups) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(item.provider.shortLabel) · \(item.model)")
                                .font(LedgerFont.sansSm(semibold: true))
                                .foregroundStyle(LedgerColor.inkPrimary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Text("\(item.runs) run\(item.runs == 1 ? "" : "s") · \(item.hasTokenTelemetry ? "\(formatInt(item.totalTokens)) tok" : "image/no-tok")")
                                .font(LedgerFont.sansSm())
                                .monospacedDigit()
                                .foregroundStyle(LedgerColor.inkSecondary)
                        }
                    }
                }
            }

            Text("Tip: Provider dashboards (such as Google AI Studio & Cloud Billing) often group daily quotas in UTC/PT and include thinking + Google Search grounding tokens inside total tokens.")
                .font(LedgerFont.serifSmItalic())
                .foregroundStyle(LedgerColor.inkSecondary)
        }
        .softPanel()
    }

    private func tokenStatCell(label: String, value: Int, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(LedgerFont.sansSm())
                .tracking(0.8)
                .foregroundStyle(LedgerColor.inkSecondary)
            Text(formatInt(value))
                .font(LedgerFont.sansMd(semibold: true))
                .monospacedDigit()
                .foregroundStyle(highlight ? LedgerColor.warmTerracotta : LedgerColor.inkPrimary)
        }
    }

    private var utilityActionsBar: some View {
        HStack(spacing: 8) {
            Button {
                copyCSVToClipboard()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Copy CSV")
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: false, fullWidth: true))

            Button {
                LedgerHaptics.light()
                pendingConfirm = PendingActionConfirmation(
                    title: "Clear API & Token History?",
                    message: "Removes all \(store.aiRunLogs.count) recorded AI run log entries from this device. Your saved API keys are not affected.",
                    confirmLabel: "Clear History",
                    isDestructive: true
                ) {
                    store.clearAIRunHistory()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Clear Log")
                }
            }
            .buttonStyle(WarmActionButtonStyle(isActive: false, fullWidth: true))
        }
    }

    private var emptyStatePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No API runs recorded in this view yet.")
                .font(LedgerFont.serifMd(semibold: true))
                .foregroundStyle(LedgerColor.inkPrimary)
            Text("Every Test Ping, Recipe Search, Meal Macro Estimate, Routine Builder, Recipe Import, and Dish Image request will log its exact model, latency, HTTP status, and token breakdown here.")
                .font(LedgerFont.serifMd(italic: true))
                .foregroundStyle(LedgerColor.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softPanel()
    }

    private func runCard(_ entry: AIRunLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(entry.succeeded ? LedgerColor.verifiedSage : LedgerColor.errorRust)
                    .frame(width: 7, height: 7)

                Text(entry.featureLabel)
                    .font(LedgerFont.serifMd(semibold: true))
                    .foregroundStyle(LedgerColor.inkPrimary)

                Spacer(minLength: 4)

                Text(formatRunTimestamp(entry.createdAt))
                    .font(LedgerFont.sansSm())
                    .monospacedDigit()
                    .foregroundStyle(LedgerColor.inkSecondary)
            }

            HStack(spacing: 6) {
                let statusTag = entry.httpStatus > 0 ? "HTTP \(entry.httpStatus)" : "NET ERR"
                Text("\(entry.provider.shortLabel) · \(entry.model) · \(entry.latencyMs) ms · \(statusTag)")
                    .font(LedgerFont.sansSm(semibold: true))
                    .foregroundStyle(entry.succeeded ? LedgerColor.inkSecondary : LedgerColor.errorRust)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            if entry.usageReported {
                HStack(spacing: 10) {
                    Text("TOTAL \(formatInt(entry.totalTokens))")
                        .font(LedgerFont.sansSm(semibold: true))
                        .foregroundStyle(LedgerColor.inkPrimary)

                    Text("In \(formatInt(entry.inputTokens)) · Out \(formatInt(entry.outputTokens))")
                        .font(LedgerFont.sansSm())
                        .foregroundStyle(LedgerColor.inkSecondary)

                    if entry.thinkingTokens > 0 {
                        Text("Think \(formatInt(entry.thinkingTokens))")
                            .font(LedgerFont.sansSm(semibold: true))
                            .foregroundStyle(LedgerColor.warmTerracotta)
                    }

                    if entry.toolTokens > 0 {
                        Text("Search \(formatInt(entry.toolTokens))")
                            .font(LedgerFont.sansSm(semibold: true))
                            .foregroundStyle(LedgerColor.warmTerracotta)
                    }

                    if entry.cachedTokens > 0 {
                        Text("Cache \(formatInt(entry.cachedTokens))")
                            .font(LedgerFont.sansSm())
                            .foregroundStyle(LedgerColor.inkSecondary)
                    }
                }
                .monospacedDigit()
            } else if entry.succeeded {
                Text("No token metadata returned by endpoint (image or fixed-unit call)")
                    .font(LedgerFont.serifSmItalic())
                    .foregroundStyle(LedgerColor.inkSecondary)
            }

            if !entry.note.isEmpty {
                Text(entry.note)
                    .font(LedgerFont.serifSmItalic())
                    .foregroundStyle(entry.succeeded ? LedgerColor.inkSecondary : LedgerColor.errorRust)
                    .lineLimit(3)
            }

            if !entry.requestId.isEmpty {
                Button {
                    UIPasteboard.general.string = entry.requestId
                    LedgerHaptics.light()
                    store.showToast("Copied request ID")
                } label: {
                    HStack(spacing: 4) {
                        Text("ID: \(entry.requestId)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9))
                    }
                    .font(LedgerFont.sansSm())
                    .foregroundStyle(LedgerColor.inkSecondary.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LedgerColor.parchmentLight.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LedgerColor.inkPrimary.opacity(0.14), lineWidth: 0.9)
        )
    }

    private func formatInt(_ value: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    private func copyCSVToClipboard() {
        var lines: [String] = [
            "timestamp_utc,provider,auth_mode,feature,model,status,http_status,latency_ms,input_tokens,output_tokens,thinking_tokens,tool_tokens,cached_tokens,total_tokens,usage_reported,request_id,note"
        ]
        for r in filteredLogs {
            let escapedNote = r.note.replacingOccurrences(of: "\"", with: "\"\"")
            let escapedModel = r.model.replacingOccurrences(of: "\"", with: "\"\"")
            let escapedReq = r.requestId.replacingOccurrences(of: "\"", with: "\"\"")
            let statusStr = r.succeeded ? "ok" : "error"
            lines.append(
                "\(r.createdAt),\(r.provider.rawValue),\(r.authMode.rawValue),\(r.feature),\"\(escapedModel)\",\(statusStr),\(r.httpStatus),\(r.latencyMs),\(r.inputTokens),\(r.outputTokens),\(r.thinkingTokens),\(r.toolTokens),\(r.cachedTokens),\(r.totalTokens),\(r.usageReported),\"\(escapedReq)\",\"\(escapedNote)\""
            )
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        LedgerHaptics.medium()
        store.showToast("Copied \(filteredLogs.count) run(s) as CSV")
    }
}

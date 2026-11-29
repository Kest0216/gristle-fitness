// MARK: - WTF-Forecast Style Roast & Moderation Engine
//
// Loads bundled domain/audience-segmented quips from `roast_quips.json` and enforces daily caps,
// cooldown windows, action cadence, severity-weighted probabilities, and recent-ID deduping so
// commentary lands in moderation rather than spamming every action.

import Foundation

private struct RoastCatalogFile: Codable {
    let version: Int
    let quips: [RoastQuip]
}

@MainActor
final class RoastEngine {
    static let shared = RoastEngine()

    private let db = DatabaseManager.shared
    private let quips: [RoastQuip]

    private let maxDailyTotal = 4
    private let maxDailyNotifications = 1
    private let bannerCooldownSeconds: TimeInterval = 1200 // 20 min
    private let verifyCooldownSeconds: TimeInterval = 900  // 15 min
    private let minActionsBetweenNonHigh = 2
    private let recentHistoryLimit = 15

    private enum Key {
        static let dayISO = "roast_day_iso"
        static let dailyCount = "roast_daily_count"
        static let dailyNotifCount = "roast_daily_notif_count"
        static let lastFiredTS = "roast_last_fired_ts"
        static let actionsSinceLast = "roast_actions_since_last"
        static let suppressedStreak = "roast_suppressed_streak"
        static let recentIDs = "roast_recent_ids"
    }

    private static let fallbackQuips: [RoastQuip] = [
        RoastQuip(
            id: "fallback_mfo",
            domain: .macros,
            trigger: .mealFullOvershoot,
            audience: .unisex,
            channels: [.banner, .verify],
            severity: .medium,
            text: "Goddamn, you ate that whole fucking thing? Jeeesuuus..."
        ),
        RoastQuip(
            id: "fallback_nst",
            domain: .macros,
            trigger: .nutrientStreak,
            audience: .unisex,
            channels: [.banner, .notification],
            severity: .high,
            text: "It's totally fine to consume that much {nutrient} — universities are always looking for cadavers."
        ),
        RoastQuip(
            id: "fallback_wsk",
            domain: .workouts,
            trigger: .workoutSkipOrRemove,
            audience: .unisex,
            channels: [.banner, .verify],
            severity: .medium,
            text: "Skipping it? That's fine, your muscles were probably tired from carrying your excuses anyway."
        ),
    ]

    private init() {
        if let url = Bundle.main.url(forResource: "roast_quips", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(RoastCatalogFile.self, from: data),
           !decoded.quips.isEmpty {
            self.quips = decoded.quips
        } else {
            self.quips = Self.fallbackQuips
        }
    }

    func evaluate(
        trigger: RoastTrigger,
        domain: RoastDomain,
        severity: RoastSeverity,
        preferredChannel: RoastChannel,
        audience: RoastAudience,
        enabled: Bool,
        notificationsEnabled: Bool,
        tokens: [String: String] = [:]
    ) -> (channel: RoastChannel, text: String)? {
        guard enabled else { return nil }

        rollDayIfNeeded()

        let dailyCount = intSetting(Key.dailyCount)
        if dailyCount >= maxDailyTotal {
            return nil
        }

        let now = Date().timeIntervalSince1970
        let lastFired = doubleSetting(Key.lastFiredTS)
        let cooldown = preferredChannel == .verify ? verifyCooldownSeconds : bannerCooldownSeconds
        if lastFired > 0 && (now - lastFired) < cooldown {
            return nil
        }

        var actionsSince = intSetting(Key.actionsSinceLast) + 1
        setIntSetting(Key.actionsSinceLast, value: actionsSince)

        if severity != .high && actionsSince < minActionsBetweenNonHigh {
            return nil
        }

        let suppressed = intSetting(Key.suppressedStreak)
        let baseProb: Double = {
            switch severity {
            case .low: return 0.35
            case .medium: return 0.55
            case .high: return 0.80
            }
        }()
        let pityBoost = 0.15 * Double(min(3, suppressed))
        let effectiveProb = min(0.95, baseProb + pityBoost)

        guard Double.random(in: 0..<1) < effectiveProb else {
            setIntSetting(Key.suppressedStreak, value: suppressed + 1)
            return nil
        }

        var resolvedChannel = preferredChannel
        let dailyNotifs = intSetting(Key.dailyNotifCount)
        if preferredChannel == .banner && notificationsEnabled && dailyNotifs < maxDailyNotifications && severity == .high {
            let supportsNotif = quips.contains {
                $0.domain == domain && $0.trigger == trigger && $0.channels.contains(.notification)
            }
            if supportsNotif && Double.random(in: 0..<1) < 0.40 {
                resolvedChannel = .notification
            }
        }

        guard let chosen = pickQuip(
            trigger: trigger,
            domain: domain,
            channel: resolvedChannel,
            audience: audience
        ) else {
            return nil
        }

        recordFire(quipId: chosen.id, channel: resolvedChannel, timestamp: now)
        actionsSince = 0
        setIntSetting(Key.actionsSinceLast, value: actionsSince)

        return (resolvedChannel, render(chosen.text, tokens: tokens))
    }

    func samplePreviewQuip(audience: RoastAudience) -> String {
        let pool = quipsForAudience(audience, from: quips.filter { $0.channels.contains(.banner) })
        let fallback = pool.isEmpty ? quips : pool
        let chosen = fallback.randomElement() ?? Self.fallbackQuips[0]
        return render(
            chosen.text,
            tokens: [
                "nutrient": "sugar",
                "meal": "Triple Bacon Melt",
                "kcal": "1,450",
                "exercise": "Barbell Squat",
                "days": "6",
            ]
        )
    }

    func resetModerationState() {
        db.setSetting(Key.dayISO, value: "")
        setIntSetting(Key.dailyCount, value: 0)
        setIntSetting(Key.dailyNotifCount, value: 0)
        db.setSetting(Key.lastFiredTS, value: "0")
        setIntSetting(Key.actionsSinceLast, value: 0)
        setIntSetting(Key.suppressedStreak, value: 0)
        db.setSetting(Key.recentIDs, value: "[]")
    }

    // MARK: - Selection & Persistence Helpers

    private func pickQuip(
        trigger: RoastTrigger,
        domain: RoastDomain,
        channel: RoastChannel,
        audience: RoastAudience
    ) -> RoastQuip? {
        let matchingTrigger = quips.filter {
            $0.domain == domain && $0.trigger == trigger && $0.channels.contains(channel)
        }
        let basePool = matchingTrigger.isEmpty
            ? quips.filter { $0.domain == domain && $0.trigger == trigger }
            : matchingTrigger
        guard !basePool.isEmpty else { return nil }

        let recent = Set(loadRecentIDs())
        let freshPool = basePool.filter { !recent.contains($0.id) }
        let candidatePool = freshPool.isEmpty ? basePool : freshPool

        let audiencePool = quipsForAudience(audience, from: candidatePool)
        return audiencePool.randomElement() ?? candidatePool.randomElement()
    }

    private func quipsForAudience(_ audience: RoastAudience, from pool: [RoastQuip]) -> [RoastQuip] {
        switch audience {
        case .unisex:
            let u = pool.filter { $0.audience == .unisex }
            return u.isEmpty ? pool : u
        case .male:
            let gendered = pool.filter { $0.audience == .male }
            let unisex = pool.filter { $0.audience == .unisex }
            if !gendered.isEmpty && (unisex.isEmpty || Double.random(in: 0..<1) < 0.65) {
                return gendered
            }
            return unisex.isEmpty ? gendered : unisex
        case .female:
            let gendered = pool.filter { $0.audience == .female }
            let unisex = pool.filter { $0.audience == .unisex }
            if !gendered.isEmpty && (unisex.isEmpty || Double.random(in: 0..<1) < 0.65) {
                return gendered
            }
            return unisex.isEmpty ? gendered : unisex
        }
    }

    private func render(_ template: String, tokens: [String: String]) -> String {
        var out = template
        for (k, v) in tokens {
            out = out.replacingOccurrences(of: "{\(k)}", with: v)
        }
        return out
    }

    private func rollDayIfNeeded() {
        let today = DatabaseManager.isoDate()
        let saved = db.getSetting(Key.dayISO, default: "")
        if saved != today {
            db.setSetting(Key.dayISO, value: today)
            setIntSetting(Key.dailyCount, value: 0)
            setIntSetting(Key.dailyNotifCount, value: 0)
        }
    }

    private func recordFire(quipId: String, channel: RoastChannel, timestamp: TimeInterval) {
        setIntSetting(Key.dailyCount, value: intSetting(Key.dailyCount) + 1)
        if channel == .notification {
            setIntSetting(Key.dailyNotifCount, value: intSetting(Key.dailyNotifCount) + 1)
        }
        db.setSetting(Key.lastFiredTS, value: String(timestamp))
        setIntSetting(Key.suppressedStreak, value: 0)

        var recent = loadRecentIDs().filter { $0 != quipId }
        recent.append(quipId)
        if recent.count > recentHistoryLimit {
            recent = Array(recent.suffix(recentHistoryLimit))
        }
        if let data = try? JSONEncoder().encode(recent),
           let json = String(data: data, encoding: .utf8) {
            db.setSetting(Key.recentIDs, value: json)
        }
    }

    private func loadRecentIDs() -> [String] {
        let raw = db.getSetting(Key.recentIDs, default: "[]")
        guard let data = raw.data(using: .utf8),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return arr
    }

    private func intSetting(_ key: String) -> Int {
        Int(db.getSetting(key, default: "0")) ?? 0
    }

    private func setIntSetting(_ key: String, value: Int) {
        db.setSetting(key, value: String(value))
    }

    private func doubleSetting(_ key: String) -> Double {
        Double(db.getSetting(key, default: "0")) ?? 0
    }
}

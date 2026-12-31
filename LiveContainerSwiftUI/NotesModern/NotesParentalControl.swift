//
//  NotesParentalControl.swift
//  Note's
//
//  Contrôle parental 100 % local : code parent, apps bloquées, limites de temps
//  par app et par jour, plages horaires, heure du coucher, quota quotidien,
//  bonus et déverrouillage temporaire, demandes de temps supplémentaire,
//  statistiques, historique et protections (installation, suppression,
//  réglages, import de données).
//
//  Tout est stocké dans Application Support (NotesParentalControl/state.json) :
//  aucune donnée ne quitte l'iPhone en dehors de la synchronisation de
//  sauvegarde choisie par l'utilisateur.
//

import Combine
import CryptoKit
import Foundation
import SwiftUI
import UIKit

// MARK: - Modèles

struct NotesParentalTimeWindow: Codable, Hashable, Identifiable {
    var id: UUID
    var startMinute: Int
    var endMinute: Int

    init(id: UUID = UUID(), startMinute: Int, endMinute: Int) {
        self.id = id
        self.startMinute = startMinute
        self.endMinute = endMinute
    }

    func contains(minute: Int) -> Bool {
        let s = ((startMinute % 1440) + 1440) % 1440
        let e = ((endMinute % 1440) + 1440) % 1440
        let m = ((minute % 1440) + 1440) % 1440
        if s == e { return true }
        if s < e { return m >= s && m < e }
        return m >= s || m < e
    }
}

struct NotesParentalDayRule: Codable, Hashable {
    var allowed: Bool = true
    var windows: [NotesParentalTimeWindow] = [
        NotesParentalTimeWindow(startMinute: 8 * 60, endMinute: 20 * 60)
    ]

    static let standard = NotesParentalDayRule()
}

struct NotesParentalAppRule: Codable, Hashable {
    var blocked: Bool = false
    var dailyLimitMinutes: Int = 0
    var customScheduleEnabled: Bool = false
    var allowedWindows: [NotesParentalTimeWindow] = [
        NotesParentalTimeWindow(startMinute: 8 * 60, endMinute: 20 * 60)
    ]
}

struct NotesParentalEvent: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var date: Date
    var kind: String
    var title: String
    var appName: String = ""
}

struct NotesParentalBonusRequest: Codable, Hashable {
    var id: UUID = UUID()
    var date: Date
    var requestedMinutes: Int
    var appName: String
    var reason: String
}

enum NotesParentalBlockReason: Equatable {
    case appBlocked
    case bedtime(until: Date?)
    case outsideHours
    case dailyQuota
    case appLimit
    case scheduleClosed
}

struct NotesParentalDecision: Equatable {
    var allowed: Bool
    var title: String
    var message: String
    var canRequestExtra: Bool = false
    var isAppBlocked: Bool = false

    static let allowed = NotesParentalDecision(allowed: true, title: "", message: "")
}

struct NotesParentalGlobalLock: Equatable {
    var kind: String        // "bedtime" | "schedule" | "quota"
    var title: String
    var message: String
    var until: Date?
}

enum NotesParentalPINResult: Equatable {
    case ok
    case wrong
    case lockedOut(seconds: Int)
    case notConfigured
}

enum NotesParentalProtectedAction: String, Identifiable {
    case install
    case delete
    case changeSettings
    case importData

    var id: String { rawValue }

    var title: String {
        switch self {
        case .install: return "Installer une app"
        case .delete: return "Supprimer une app ou des données"
        case .changeSettings: return "Modifier les réglages"
        case .importData: return "Importer des données"
        }
    }

    var subtitle: String {
        switch self {
        case .install: return "Le contrôle parental demande le code parent pour installer une nouvelle app."
        case .delete: return "Le contrôle parental demande le code parent pour supprimer une app ou ses données."
        case .changeSettings: return "Le contrôle parental demande le code parent pour modifier ce réglage."
        case .importData: return "Le contrôle parental demande le code parent pour importer des données."
        }
    }

    var icon: String {
        switch self {
        case .install: return "plus.app.fill"
        case .delete: return "trash.fill"
        case .changeSettings: return "gearshape.fill"
        case .importData: return "square.and.arrow.down.fill"
        }
    }
}

struct NotesParentalState: Codable {
    var isEnabled: Bool = false
    var pinSalt: String = ""
    var pinHash: String = ""

    // Quotas
    var dailyQuotaMinutes: Int = 0
    var weekendQuotaEnabled: Bool = false
    var weekendQuotaMinutes: Int = 0
    var bonusMinutes: Int = 0
    var bonusDayKey: String = ""

    // Heure du coucher (peut passer minuit)
    var bedtimeEnabled: Bool = false
    var bedtimeStart: Int = 21 * 60
    var bedtimeEnd: Int = 7 * 60

    // Plages horaires autorisées (par jour de la semaine)
    var scheduleEnabled: Bool = false
    var dayRules: [String: NotesParentalDayRule] = [:]

    // Règles par app
    var appRules: [String: NotesParentalAppRule] = [:]
    var appNames: [String: String] = [:]

    // Options
    var allowExtraTimeRequests: Bool = true
    var requirePINToInstall: Bool = true
    var requirePINToDelete: Bool = true
    var requirePINToChangeSettings: Bool = true
    var requirePINToImportData: Bool = true

    // Déverrouillage temporaire / pause
    var temporaryUnlockUntil: Date? = nil
    var pausedUntil: Date? = nil

    var pendingRequest: NotesParentalBonusRequest? = nil

    // Statistiques : "yyyy-MM-dd" -> bundleID -> secondes
    var usage: [String: [String: Int]] = [:]
    var events: [NotesParentalEvent] = []

    init() {}

    enum CodingKeys: String, CodingKey {
        case isEnabled, pinSalt, pinHash, dailyQuotaMinutes, weekendQuotaEnabled, weekendQuotaMinutes,
             bonusMinutes, bonusDayKey, bedtimeEnabled, bedtimeStart, bedtimeEnd, scheduleEnabled,
             dayRules, appRules, appNames, allowExtraTimeRequests, requirePINToInstall,
             requirePINToDelete, requirePINToChangeSettings, requirePINToImportData,
             temporaryUnlockUntil, pausedUntil, pendingRequest, usage, events
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        pinSalt = try c.decodeIfPresent(String.self, forKey: .pinSalt) ?? ""
        pinHash = try c.decodeIfPresent(String.self, forKey: .pinHash) ?? ""
        dailyQuotaMinutes = try c.decodeIfPresent(Int.self, forKey: .dailyQuotaMinutes) ?? 0
        weekendQuotaEnabled = try c.decodeIfPresent(Bool.self, forKey: .weekendQuotaEnabled) ?? false
        weekendQuotaMinutes = try c.decodeIfPresent(Int.self, forKey: .weekendQuotaMinutes) ?? 0
        bonusMinutes = try c.decodeIfPresent(Int.self, forKey: .bonusMinutes) ?? 0
        bonusDayKey = try c.decodeIfPresent(String.self, forKey: .bonusDayKey) ?? ""
        bedtimeEnabled = try c.decodeIfPresent(Bool.self, forKey: .bedtimeEnabled) ?? false
        bedtimeStart = try c.decodeIfPresent(Int.self, forKey: .bedtimeStart) ?? 21 * 60
        bedtimeEnd = try c.decodeIfPresent(Int.self, forKey: .bedtimeEnd) ?? 7 * 60
        scheduleEnabled = try c.decodeIfPresent(Bool.self, forKey: .scheduleEnabled) ?? false
        dayRules = try c.decodeIfPresent([String: NotesParentalDayRule].self, forKey: .dayRules) ?? [:]
        appRules = try c.decodeIfPresent([String: NotesParentalAppRule].self, forKey: .appRules) ?? [:]
        appNames = try c.decodeIfPresent([String: String].self, forKey: .appNames) ?? [:]
        allowExtraTimeRequests = try c.decodeIfPresent(Bool.self, forKey: .allowExtraTimeRequests) ?? true
        requirePINToInstall = try c.decodeIfPresent(Bool.self, forKey: .requirePINToInstall) ?? true
        requirePINToDelete = try c.decodeIfPresent(Bool.self, forKey: .requirePINToDelete) ?? true
        requirePINToChangeSettings = try c.decodeIfPresent(Bool.self, forKey: .requirePINToChangeSettings) ?? true
        requirePINToImportData = try c.decodeIfPresent(Bool.self, forKey: .requirePINToImportData) ?? true
        temporaryUnlockUntil = try c.decodeIfPresent(Date.self, forKey: .temporaryUnlockUntil)
        pausedUntil = try c.decodeIfPresent(Date.self, forKey: .pausedUntil)
        pendingRequest = try c.decodeIfPresent(NotesParentalBonusRequest.self, forKey: .pendingRequest)
        usage = try c.decodeIfPresent([String: [String: Int]].self, forKey: .usage) ?? [:]
        events = try c.decodeIfPresent([NotesParentalEvent].self, forKey: .events) ?? []
    }
}

// MARK: - Gestionnaire

@MainActor
final class NotesParentalControlManager: ObservableObject {
    static let shared = NotesParentalControlManager()

    @Published private(set) var state: NotesParentalState
    @Published private(set) var now: Date = Date()
    @Published private(set) var pinLockedUntil: Date? = nil
    @Published private(set) var pinFailedAttempts: Int = 0
    @Published var pendingAuthRequest: NotesParentalAuthRequest? = nil

    private var timer: Timer?
    private var isApplyingRemoteRules = false
    private var activeSession: (bundleID: String, name: String, startedAt: Date)?
    private let dayFormatter: DateFormatter
    private let stateDirectory: URL

    static let weekdayOrder: [Int] = [2, 3, 4, 5, 6, 7, 1]

    static func weekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "Dimanche"
        case 2: return "Lundi"
        case 3: return "Mardi"
        case 4: return "Mercredi"
        case 5: return "Jeudi"
        case 6: return "Vendredi"
        case 7: return "Samedi"
        default: return "Jour"
        }
    }

    static func weekdayShortName(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "Dim"
        case 2: return "Lun"
        case 3: return "Mar"
        case 4: return "Mer"
        case 5: return "Jeu"
        case 6: return "Ven"
        case 7: return "Sam"
        default: return "?"
        }
    }

    static func formatMinutes(_ minutes: Int) -> String {
        let total = max(0, minutes)
        let h = total / 60
        let m = total % 60
        if h > 0 && m > 0 { return "\(h) h \(String(format: "%02d", m))" }
        if h > 0 { return "\(h) h" }
        return "\(m) min"
    }

    static func formatDuration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h) h \(String(format: "%02d", m))" }
        return "\(m) min"
    }

    static func formatClock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    private init() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        dayFormatter = f
        let base = LCDataRoot.appSupportURL
            .appendingPathComponent("NotesParentalControl", isDirectory: true)
        stateDirectory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let url = base.appendingPathComponent("state.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(NotesParentalState.self, from: data) {
            state = decoded
        } else {
            state = NotesParentalState()
        }
        pruneOldUsage()
    }

    // MARK: Cycle de vie

    func start() {
        installClock()
        tick()
    }

    private func installClock() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 11, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        now = Date()
        rollActiveSessionIfNeeded()
    }

    /// Compte le temps de l'app en cours par tranches pendant que Note's tourne,
    /// pour que les quotas restent justes même si l'app est tuée en arrière-plan.
    private func rollActiveSessionIfNeeded() {
        guard let session = activeSession else { return }
        let elapsed = now.timeIntervalSince(session.startedAt)
        guard elapsed >= 5 else { return }
        activeSession = (session.bundleID, session.name, now)
        addUsage(bundleID: session.bundleID, seconds: Int(elapsed), on: session.startedAt)
        save()
    }

    func refreshNow() {
        now = Date()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            finalizeActiveSession()
            now = Date()
        case .background, .inactive:
            now = Date()
        @unknown default:
            break
        }
    }

    // MARK: Persistance

    private var stateURL: URL {
        stateDirectory.appendingPathComponent("state.json")
    }

    private func pruneOldUsage() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date()
        let cutoffKey = dayKey(for: cutoff)
        state.usage = state.usage.filter { $0.key >= cutoffKey }
    }

    func save() {
        pruneOldUsage()
        let url = stateURL
        let snapshot = state
        do {
            try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            NSLog("[NotesParental] save failed: \(error)")
        }
        NotesAutoBackupManager.shared.noteDataChanged("parental")
        if !isApplyingRemoteRules {
            NotesParentalServerSync.shared.noteStateChanged()
        }
    }

    // MARK: - Règles reçues du serveur parent

    /// Applique les règles venues du téléphone parent sans toucher au code parent,
    /// à l'usage, aux bonus, aux pauses, aux demandes ni à l'historique local.
    func applyRemoteRules(_ rules: NotesParentalRulesSnapshot) {
        isApplyingRemoteRules = true
        state.isEnabled = rules.isEnabled
        state.dailyQuotaMinutes = rules.dailyQuotaMinutes
        state.weekendQuotaEnabled = rules.weekendQuotaEnabled
        state.weekendQuotaMinutes = rules.weekendQuotaMinutes
        state.bedtimeEnabled = rules.bedtimeEnabled
        state.bedtimeStart = rules.bedtimeStart
        state.bedtimeEnd = rules.bedtimeEnd
        state.scheduleEnabled = rules.scheduleEnabled
        state.dayRules = rules.dayRules
        state.appRules = rules.appRules
        state.appNames = rules.appNames
        state.allowExtraTimeRequests = rules.allowExtraTimeRequests
        state.requirePINToInstall = rules.requirePINToInstall
        state.requirePINToDelete = rules.requirePINToDelete
        state.requirePINToChangeSettings = rules.requirePINToChangeSettings
        state.requirePINToImportData = rules.requirePINToImportData
        log(kind: "settings", title: "Règles mises à jour depuis le serveur parent")
        save()
        isApplyingRemoteRules = false
        now = Date()
    }

    // MARK: Aides date / heures

    func dayKey(for date: Date = Date()) -> String {
        dayFormatter.string(from: date)
    }

    func minutesOfDay(for date: Date = Date()) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    func weekday(of date: Date = Date()) -> Int {
        Calendar.current.component(.weekday, from: date)
    }

    func isWeekend(_ date: Date = Date()) -> Bool {
        let w = weekday(of: date)
        return w == 1 || w == 7
    }

    func date(fromMinute minute: Int, on date: Date = Date()) -> Date {
        let start = Calendar.current.startOfDay(for: date)
        return start.addingTimeInterval(TimeInterval(minute * 60))
    }

    func weekdayKey(_ weekday: Int) -> String { String(weekday) }

    func dayRule(for date: Date = Date()) -> NotesParentalDayRule {
        state.dayRules[weekdayKey(weekday(of: date))] ?? NotesParentalDayRule.standard
    }

    func dayRule(weekday: Int) -> NotesParentalDayRule {
        state.dayRules[weekdayKey(weekday)] ?? NotesParentalDayRule.standard
    }

    // MARK: Code parent

    var hasParentPIN: Bool { !state.pinHash.isEmpty }

    var isEnabledAndProtected: Bool { state.isEnabled && hasParentPIN }

    private static func sha256Hex(salt: String, code: String) -> String {
        let data = Data("\(salt)::\(code)::notes_parental_v1".utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func setParentPIN(_ digits: String) -> Bool {
        let filtered = digits.filter(\.isNumber)
        guard (4...8).contains(filtered.count) else { return false }
        let salt = UUID().uuidString + "-" + String(UInt64.random(in: 100_000...999_999_999))
        state.pinSalt = salt
        state.pinHash = Self.sha256Hex(salt: salt, code: filtered)
        pinFailedAttempts = 0
        pinLockedUntil = nil
        log(kind: "pin", title: "Code parent enregistré")
        save()
        return true
    }

    func verifyParentPIN(_ candidate: String) -> NotesParentalPINResult {
        let date = Date()
        if let until = pinLockedUntil, until > date {
            return .lockedOut(seconds: Int(until.timeIntervalSince(date).rounded(.up)))
        }
        if pinLockedUntil != nil { pinLockedUntil = nil }
        guard hasParentPIN else { return .notConfigured }
        let clean = candidate.filter(\.isNumber)
        let hash = Self.sha256Hex(salt: state.pinSalt, code: clean)
        if hash == state.pinHash {
            pinFailedAttempts = 0
            pinLockedUntil = nil
            objectWillChange.send()
            return .ok
        }
        pinFailedAttempts += 1
        if pinFailedAttempts >= 5 {
            let delays = [60, 120, 300, 900]
            let level = max(0, min(delays.count - 1, (pinFailedAttempts - 5) / 5))
            pinLockedUntil = date.addingTimeInterval(TimeInterval(delays[level]))
            pinFailedAttempts = 0
            log(kind: "pin", title: "Trop d'essais de code parent — saisie bloquée")
        }
        objectWillChange.send()
        return .wrong
    }

    var pinLockoutRemaining: Int {
        guard let until = pinLockedUntil else { return 0 }
        return max(0, Int(until.timeIntervalSince(Date()).rounded(.up)))
    }

    // MARK: Activation / désactivation

    func setEnabled(_ enabled: Bool) {
        guard enabled != state.isEnabled else { return }
        if enabled {
            guard hasParentPIN else { return }
            for wd in 1...7 {
                let key = weekdayKey(wd)
                if state.dayRules[key] == nil {
                    state.dayRules[key] = NotesParentalDayRule.standard
                }
            }
        }
        state.isEnabled = enabled
        if !enabled {
            state.temporaryUnlockUntil = nil
        }
        log(kind: "settings", title: enabled ? "Contrôle parental activé" : "Contrôle parental désactivé")
        save()
    }

    func resetAll() {
        state = NotesParentalState()
        activeSession = nil
        pinFailedAttempts = 0
        pinLockedUntil = nil
        save()
    }

    // MARK: Réglages simples

    func setDailyQuota(_ minutes: Int) {
        state.dailyQuotaMinutes = max(0, minutes)
        save()
    }

    func setWeekendQuotaEnabled(_ on: Bool) {
        state.weekendQuotaEnabled = on
        if on && state.weekendQuotaMinutes == 0 {
            state.weekendQuotaMinutes = max(60, state.dailyQuotaMinutes)
        }
        save()
    }

    func setWeekendQuota(_ minutes: Int) {
        state.weekendQuotaMinutes = max(0, minutes)
        save()
    }

    func setBedtimeEnabled(_ on: Bool) {
        state.bedtimeEnabled = on
        save()
    }

    func setBedtime(start: Int, end: Int) {
        state.bedtimeStart = ((start % 1440) + 1440) % 1440
        state.bedtimeEnd = ((end % 1440) + 1440) % 1440
        save()
    }

    func setScheduleEnabled(_ on: Bool) {
        state.scheduleEnabled = on
        if on {
            for wd in 1...7 where state.dayRules[weekdayKey(wd)] == nil {
                state.dayRules[weekdayKey(wd)] = NotesParentalDayRule.standard
            }
        }
        save()
    }

    func setAllowExtraTimeRequests(_ on: Bool) {
        state.allowExtraTimeRequests = on
        save()
    }

    func setRequirePIN(_ on: Bool, for action: NotesParentalProtectedAction) {
        switch action {
        case .install: state.requirePINToInstall = on
        case .delete: state.requirePINToDelete = on
        case .changeSettings: state.requirePINToChangeSettings = on
        case .importData: state.requirePINToImportData = on
        }
        save()
    }

    func requiresPIN(for action: NotesParentalProtectedAction) -> Bool {
        guard isEnabledAndProtected else { return false }
        switch action {
        case .install: return state.requirePINToInstall
        case .delete: return state.requirePINToDelete
        case .changeSettings: return state.requirePINToChangeSettings
        case .importData: return state.requirePINToImportData
        }
    }

    // MARK: Autorisation d'action protégée (feuille présentée par LCTabView)

    func enqueueAuthorization(_ request: NotesParentalAuthRequest) {
        if let existing = pendingAuthRequest {
            existing.resolve(false)
        }
        pendingAuthRequest = request
    }

    func finishAuthorization(_ request: NotesParentalAuthRequest, allowed: Bool) {
        request.resolve(allowed)
        if pendingAuthRequest?.id == request.id {
            pendingAuthRequest = nil
        }
    }

    // MARK: Journées / plages

    func updateDayRule(_ weekday: Int, _ mutate: (inout NotesParentalDayRule) -> Void) {
        let key = weekdayKey(weekday)
        var rule = state.dayRules[key] ?? NotesParentalDayRule.standard
        mutate(&rule)
        state.dayRules[key] = rule
        save()
    }

    func updateAppRule(_ bundleID: String, _ mutate: (inout NotesParentalAppRule) -> Void) {
        var rule = state.appRules[bundleID] ?? NotesParentalAppRule()
        mutate(&rule)
        state.appRules[bundleID] = rule
        save()
    }

    func appRule(for bundleID: String) -> NotesParentalAppRule {
        state.appRules[bundleID] ?? NotesParentalAppRule()
    }

    func registerAppName(_ name: String, for bundleID: String) {
        guard !bundleID.isEmpty, !name.isEmpty else { return }
        if state.appNames[bundleID] != name {
            state.appNames[bundleID] = name
        }
    }

    func appDisplayName(for bundleID: String) -> String {
        if let n = state.appNames[bundleID], !n.isEmpty { return n }
        return bundleID
    }

    // MARK: Calculs de règles

    private func windowContains(start: Int, end: Int, minute: Int) -> Bool {
        NotesParentalTimeWindow(startMinute: start, endMinute: end).contains(minute: minute)
    }

    func effectiveDailyQuota(for date: Date = Date()) -> Int {
        if state.weekendQuotaEnabled && isWeekend(date) {
            return state.weekendQuotaMinutes
        }
        return state.dailyQuotaMinutes
    }

    func bonusMinutesToday(for date: Date = Date()) -> Int {
        state.bonusDayKey == dayKey(for: date) ? max(0, state.bonusMinutes) : 0
    }

    func todayUsedSeconds() -> Int {
        totalSeconds(on: Date())
    }

    func todayRemainingMinutes() -> Int? {
        let limit = effectiveDailyQuota()
        guard limit > 0 else { return nil }
        let total = limit + bonusMinutesToday()
        let used = totalSeconds() / 60
        return max(0, total - used)
    }

    private func nextBedtimeEnd(from date: Date) -> Date {
        let minute = minutesOfDay(for: date)
        let end = state.bedtimeEnd
        let start = state.bedtimeStart
        // Fin aujourd'hui si elle est après maintenant (cas normal ou nuit classique).
        if end != start {
            if start > end {
                // Coucher traversant minuit : si on est après minuit et avant la fin, la fin est aujourd'hui.
                if minute < end { return self.date(fromMinute: end, on: date) }
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
                return self.date(fromMinute: end, on: tomorrow)
            } else {
                if minute < end { return self.date(fromMinute: end, on: date) }
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
                return self.date(fromMinute: end, on: tomorrow)
            }
        }
        return date.addingTimeInterval(3600)
    }

    private func nextScheduleOpening(after date: Date) -> Date? {
        let calendar = Calendar.current
        for offset in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            let rule = dayRule(for: day)
            guard rule.allowed else { continue }
            let start = calendar.startOfDay(for: day)
            let sorted = rule.windows
                .map { (($0.startMinute % 1440) + 1440) % 1440 }
                .sorted()
            for minute in sorted {
                let candidate = start.addingTimeInterval(TimeInterval(minute * 60))
                if candidate > date {
                    if offset == 0 && minute <= minutesOfDay(for: date) && rule.windows.contains(where: { $0.contains(minute: minutesOfDay(for: date)) }) {
                        continue
                    }
                    return candidate
                }
            }
        }
        return nil
    }

    // MARK: Verrou global (écran d'accueil)

    func globalLock(at date: Date = Date()) -> NotesParentalGlobalLock? {
        guard isEnabledAndProtected else { return nil }
        if let until = state.temporaryUnlockUntil, until > date { return nil }
        if let paused = state.pausedUntil, paused > date { return nil }

        if state.bedtimeEnabled,
           windowContains(start: state.bedtimeStart, end: state.bedtimeEnd, minute: minutesOfDay(for: date)) {
            let until = nextBedtimeEnd(from: date)
            return NotesParentalGlobalLock(
                kind: "bedtime",
                title: "C'est l'heure de dormir",
                message: "Note's est verrouillé jusqu'à \(Self.formatClock(minutesOfDay(for: until))). Bonne nuit !",
                until: until
            )
        }

        if state.scheduleEnabled {
            let rule = dayRule(for: date)
            let minute = minutesOfDay(for: date)
            let allowedNow = rule.allowed && rule.windows.contains(where: { $0.contains(minute: minute) })
            if !allowedNow {
                let next = nextScheduleOpening(after: date)
                let detail: String
                if let next {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "fr_FR")
                    f.dateFormat = "EEEE HH:mm"
                    let sameDay = Calendar.current.isDate(next, inSameDayAs: date)
                    detail = sameDay
                        ? "Prochaine ouverture aujourd'hui à \(Self.formatClock(minutesOfDay(for: next)))."
                        : "Prochaine ouverture \(f.string(from: next))."
                } else {
                    detail = "Aucune plage horaire autorisée n'est définie."
                }
                return NotesParentalGlobalLock(
                    kind: "schedule",
                    title: "Hors des plages autorisées",
                    message: "Note's n'est pas disponible pour le moment. \(detail)",
                    until: next
                )
            }
        }

        let quota = effectiveDailyQuota(for: date)
        if quota > 0 {
            let totalLimit = quota + bonusMinutesToday(for: date)
            let usedMinutes = totalSeconds(on: date) / 60
            if usedMinutes >= totalLimit {
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date)) ?? date.addingTimeInterval(3600)
                return NotesParentalGlobalLock(
                    kind: "quota",
                    title: "Temps d'écran atteint",
                    message: "Les \(totalLimit) minutes d'aujourd'hui sont utilisées. Reviens demain, ou demande à un parent de déverrouiller.",
                    until: tomorrow
                )
            }
        }
        return nil
    }

    func decision(for bundleID: String, name: String, at date: Date = Date()) -> NotesParentalDecision {
        guard isEnabledAndProtected else { return .allowed }
        registerAppName(name, for: bundleID)

        // Déverrouillage parent temporaire ou pause : toutes les règles sont suspendues.
        if let until = state.temporaryUnlockUntil, until > date { return .allowed }
        if let paused = state.pausedUntil, paused > date { return .allowed }

        if let lock = globalLock(at: date) {
            return NotesParentalDecision(
                allowed: false,
                title: lock.title,
                message: lock.message,
                canRequestExtra: false,
                isAppBlocked: false
            )
        }

        let rule = appRule(for: bundleID)
        if rule.blocked {
            return NotesParentalDecision(
                allowed: false,
                title: "\(name) est bloquée",
                message: "Un parent a bloqué cette app dans le contrôle parental.",
                canRequestExtra: false,
                isAppBlocked: true
            )
        }

        let minute = minutesOfDay(for: date)
        if rule.customScheduleEnabled,
           !rule.allowedWindows.contains(where: { $0.contains(minute: minute) }) {
            let ranges = rule.allowedWindows
                .sorted { $0.startMinute < $1.startMinute }
                .map { "\(Self.formatClock($0.startMinute))–\(Self.formatClock($0.endMinute))" }
                .joined(separator: ", ")
            return NotesParentalDecision(
                allowed: false,
                title: "\(name) n'est pas disponible maintenant",
                message: ranges.isEmpty
                    ? "Aucune plage horaire n'est autorisée pour cette app."
                    : "Horaires autorisés pour cette app : \(ranges).",
                canRequestExtra: state.allowExtraTimeRequests && !ranges.isEmpty,
                isAppBlocked: false
            )
        }

        if rule.dailyLimitMinutes > 0 {
            let totalLimit = rule.dailyLimitMinutes + bonusMinutesToday(for: date)
            let usedMinutes = max(0, appSeconds(bundleID, on: date)) / 60
            if usedMinutes >= totalLimit {
                return NotesParentalDecision(
                    allowed: false,
                    title: "Limite de temps atteinte pour \(name)",
                    message: "Tu as utilisé tes \(totalLimit) minutes de \(name) aujourd'hui.",
                    canRequestExtra: state.allowExtraTimeRequests,
                    isAppBlocked: false
                )
            }
        }
        return .allowed
    }

    // MARK: Suivi du temps d'utilisation

    func beginUsage(bundleID: String, name: String) {
        finalizeActiveSession()
        registerAppName(name, for: bundleID)
        activeSession = (bundleID, name, Date())
        save()
    }

    func cancelUsage() {
        activeSession = nil
    }

    func finalizeActiveSession(at date: Date = Date()) {
        guard let session = activeSession else { return }
        activeSession = nil
        let raw = date.timeIntervalSince(session.startedAt)
        let seconds = Int(max(0, min(raw, 12 * 3600)))
        if seconds > 0 {
            addUsage(bundleID: session.bundleID, seconds: seconds, on: session.startedAt)
        }
        save()
    }

    private func addUsage(bundleID: String, seconds: Int, on date: Date) {
        let key = dayKey(for: date)
        var day = state.usage[key] ?? [:]
        day[bundleID] = (day[bundleID] ?? 0) + seconds
        state.usage[key] = day
    }

    func appSeconds(_ bundleID: String, on date: Date = Date()) -> Int {
        state.usage[dayKey(for: date)]?[bundleID] ?? 0
    }

    func totalSeconds(on date: Date = Date()) -> Int {
        let day = state.usage[dayKey(for: date)] ?? [:]
        return day.values.reduce(0, +)
    }

    func resetTodayUsage(bundleID: String? = nil) {
        let key = dayKey(for: Date())
        if let bundleID {
            var day = state.usage[key] ?? [:]
            day.removeValue(forKey: bundleID)
            state.usage[key] = day
            log(kind: "unlocked", title: "Temps du jour remis à zéro", appName: appDisplayName(for: bundleID))
        } else {
            state.usage[key] = [:]
            state.bonusMinutes = 0
            state.bonusDayKey = key
            log(kind: "unlocked", title: "Temps d'écran du jour remis à zéro")
        }
        activeSession = nil
        save()
    }

    /// Totaux des derniers jours (du plus ancien au plus récent).
    func dailyTotals(days: Int = 7, endingAt date: Date = Date()) -> [(day: Date, seconds: Int)] {
        var result: [(day: Date, seconds: Int)] = []
        let calendar = Calendar.current
        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: date)) else { continue }
            result.append((day: day, seconds: totalSeconds(on: day)))
        }
        return result
    }

    func appUsageToday() -> [(bundleID: String, seconds: Int)] {
        let day = state.usage[dayKey(for: Date())] ?? [:]
        return day.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }

    func weekTotalSeconds() -> Int {
        dailyTotals(days: 7).reduce(0) { $0 + $1.seconds }
    }

    func blockedCount(days: Int = 7) -> Int {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: Date())) ?? Date()
        return state.events.filter { $0.kind == "blocked" && $0.date >= start }.count
    }

    // MARK: Déverrouillage, bonus, demandes

    var temporaryUnlockRemaining: Int {
        guard let until = state.temporaryUnlockUntil else { return 0 }
        return max(0, Int(until.timeIntervalSince(now).rounded(.up)))
    }

    var pauseRemaining: Int {
        guard let until = state.pausedUntil else { return 0 }
        return max(0, Int(until.timeIntervalSince(now).rounded(.up)))
    }

    func setTemporaryUnlock(minutes: Int) {
        state.temporaryUnlockUntil = Date().addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        log(kind: "unlocked", title: "Déverrouillage parent (\(minutes) min)")
        save()
        now = Date()
    }

    func lockNow() {
        state.temporaryUnlockUntil = nil
        activeSession = nil
        log(kind: "settings", title: "Verrouillage immédiat")
        save()
        now = Date()
    }

    func pauseRules(hours: Int) {
        state.pausedUntil = Date().addingTimeInterval(TimeInterval(max(1, hours) * 3600))
        state.pendingRequest = nil
        log(kind: "unlocked", title: "Contrôle parental mis en pause (\(hours) h)")
        save()
        now = Date()
    }

    func resumeRules() {
        state.pausedUntil = nil
        log(kind: "settings", title: "Contrôle parental réactivé")
        save()
        now = Date()
    }

    func grantBonus(minutes: Int) {
        let key = dayKey(for: Date())
        if state.bonusDayKey != key {
            state.bonusDayKey = key
            state.bonusMinutes = 0
        }
        let granted = max(1, minutes)
        state.bonusMinutes += granted
        state.temporaryUnlockUntil = Date().addingTimeInterval(TimeInterval(granted * 60))
        log(kind: "bonus", title: "Bonus de \(granted) min accordé")
        save()
        now = Date()
    }

    func requestExtraTime(minutes: Int, appName: String, reason: String) {
        guard state.allowExtraTimeRequests else { return }
        state.pendingRequest = NotesParentalBonusRequest(
            date: Date(),
            requestedMinutes: max(1, minutes),
            appName: appName,
            reason: reason
        )
        log(kind: "request", title: "Demande de +\(minutes) min envoyée", appName: appName)
        save()
    }

    func approvePendingRequest(bonusMinutes extra: Int? = nil) {
        guard let request = state.pendingRequest else { return }
        let minutes = extra ?? request.requestedMinutes
        state.pendingRequest = nil
        grantBonus(minutes: minutes)
        log(kind: "bonus", title: "Demande acceptée : +\(minutes) min", appName: request.appName)
        save()
    }

    func refusePendingRequest() {
        if let request = state.pendingRequest {
            log(kind: "request", title: "Demande refusée", appName: request.appName)
        }
        state.pendingRequest = nil
        save()
    }

    // MARK: Journal

    func log(kind: String, title: String, appName: String = "") {
        var events = state.events
        events.insert(NotesParentalEvent(date: Date(), kind: kind, title: title, appName: appName), at: 0)
        if events.count > 400 { events = Array(events.prefix(400)) }
        state.events = events
    }

    func logBlocked(appName: String, reasonTitle: String) {
        log(kind: "blocked", title: reasonTitle, appName: appName)
        save()
    }

    func clearHistory() {
        state.events = []
        save()
    }

    func eventKindIcon(_ kind: String) -> String {
        switch kind {
        case "blocked": return "hand.raised.fill"
        case "unlocked": return "lock.open.fill"
        case "bonus": return "plus.circle.fill"
        case "request": return "bubble.left.fill"
        case "pin": return "key.fill"
        case "install": return "plus.app.fill"
        case "delete": return "trash.fill"
        default: return "gearshape.fill"
        }
    }

    // MARK: Présentation de la feuille d'autorisation

    func presentAuthorizationIfNeeded() -> Bool {
        pendingAuthRequest != nil
    }

    // MARK: Réinitialisation des règles d'app

    func resetAppRule(_ bundleID: String) {
        state.appRules.removeValue(forKey: bundleID)
        save()
    }
}

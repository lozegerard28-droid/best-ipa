//
//  NotesSecurityManager.swift
//  Note's
//

import CryptoKit
import Foundation
import LocalAuthentication
import Security
import SwiftUI
import UIKit

enum NotesGateState: Equatable {
    case onboarding
    case keypadLocked
    case decoyNotes
    case unlocked
}

enum NotesAppearanceMode: String, CaseIterable, Identifiable {
    case auto = "auto"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Automatique"
        case .light: return "Clair"
        case .dark: return "Sombre"
        }
    }

    var shortTitle: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Clair"
        case .dark: return "Sombre"
        }
    }

    var iconName: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiUserInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .auto: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum NotesAutoLockDelay: Int, CaseIterable, Identifiable {
    case immediately = 0
    case fifteenSeconds = 15
    case oneMinute = 60
    case fiveMinutes = 300
    case never = -1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .immediately: return "Immédiatement"
        case .fifteenSeconds: return "Après 15 secondes"
        case .oneMinute: return "Après 1 minute"
        case .fiveMinutes: return "Après 5 minutes"
        case .never: return "Jamais"
        }
    }
}

enum NotesWallpaperTheme: String, CaseIterable, Identifiable {
    case ios26Dynamic = "ios26_dynamic"
    case spatialBlue = "spatial_blue"
    case auroraViolet = "aurora_violet"
    case warmSand = "warm_sand"
    case pureMinimal = "pure_minimal"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ios26Dynamic: return "iOS 26 Cristal"
        case .spatialBlue: return "Bleu Spatial"
        case .auroraViolet: return "Aurore Boréale"
        case .warmSand: return "Ambre Notes"
        case .pureMinimal: return "Minimaliste Pur"
        }
    }
}

@MainActor
final class NotesSecurityManager: ObservableObject {
    static let shared = NotesSecurityManager()

    @Published var gateState: NotesGateState = .keypadLocked
    @Published var showPrivacyBlur: Bool = false
    @Published var biometricTypeString: String = "Face ID"

    /// Whether passcode lock protection is active. Users can disable it or skip code setup completely!
    @Published var isPasscodeEnabled: Bool {
        didSet { UserDefaults.standard.set(isPasscodeEnabled, forKey: Self.keyPasscodeEnabled) }
    }

    @Published var appearanceMode: NotesAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Self.keyAppearanceMode)
            applyAppearanceToAllWindows(animated: true)
        }
    }

    @Published var biometricsEnabled: Bool {
        didSet { UserDefaults.standard.set(biometricsEnabled, forKey: Self.keyBiometrics) }
    }
    @Published var stealthLaunchIntoNotes: Bool {
        didSet { UserDefaults.standard.set(stealthLaunchIntoNotes, forKey: Self.keyStealthLaunch) }
    }
    @Published var wrongCodeOpensDecoy: Bool {
        didSet { UserDefaults.standard.set(wrongCodeOpensDecoy, forKey: Self.keyWrongOpensDecoy) }
    }
    @Published var autoLockDelay: NotesAutoLockDelay {
        didSet { UserDefaults.standard.set(autoLockDelay.rawValue, forKey: Self.keyAutoLockDelay) }
    }
    @Published var privacyBlurEnabled: Bool {
        didSet { UserDefaults.standard.set(privacyBlurEnabled, forKey: Self.keyPrivacyBlur) }
    }
    @Published var wallpaperTheme: NotesWallpaperTheme {
        didSet { UserDefaults.standard.set(wallpaperTheme.rawValue, forKey: Self.keyWallpaperTheme) }
    }

    // MARK: Advanced security (Note's 2.1)
    /// Locks Note's immediately when a screenshot is taken while unlocked.
    @Published var lockOnScreenshot: Bool {
        didSet { UserDefaults.standard.set(lockOnScreenshot, forKey: Self.keyLockOnScreenshot) }
    }
    /// Covers Note's with the privacy shield while the screen is recorded / mirrored.
    @Published var hideWhenScreenCaptured: Bool {
        didSet {
            UserDefaults.standard.set(hideWhenScreenCaptured, forKey: Self.keyHideOnCapture)
            refreshScreenCaptureState()
        }
    }
    /// Progressive delay after repeated wrong codes (when the wrong code does not open the decoy).
    @Published var escalatingLockoutEnabled: Bool {
        didSet { UserDefaults.standard.set(escalatingLockoutEnabled, forKey: Self.keyEscalatingLockout) }
    }
    /// Keeps a local journal of failed unlock attempts.
    @Published var intrusionJournalEnabled: Bool {
        didSet { UserDefaults.standard.set(intrusionJournalEnabled, forKey: Self.keyIntrusionJournalEnabled) }
    }
    @Published private(set) var intrusionLog: [Date] = []
    @Published private(set) var lockoutUntil: Date? = nil
    @Published private(set) var isScreenCaptured: Bool = false
    @Published private(set) var lastSuccessfulUnlock: Date? = nil
    private(set) var consecutiveFailures: Int = 0
    private var systemObservers: [NSObjectProtocol] = []

    private(set) var passcodeLength: Int = 4

    private var backgroundEnteredDate: Date?
    private var isPerformingBiometricAuth = false

    private static let keychainService = "com.notes.vault.security.v1"
    private static let keychainAccountHash = "passcode_sha256"
    private static let fallbackVaultFile = "notes_security_vault.plist"

    private static let keyPasscodeEnabled = "NotesSec_PasscodeEnabled"
    private static let keyInitialChoiceDone = "NotesSec_InitialChoiceDone"
    private static let keyAppearanceMode = "NotesSec_AppearanceMode"
    private static let keyBiometrics = "NotesSec_BiometricsEnabled"
    private static let keyStealthLaunch = "NotesSec_StealthLaunchNotes"
    private static let keyWrongOpensDecoy = "NotesSec_WrongOpensDecoy"
    private static let keyAutoLockDelay = "NotesSec_AutoLockDelay"
    private static let keyPrivacyBlur = "NotesSec_PrivacyBlur"
    private static let keyWallpaperTheme = "NotesSec_WallpaperTheme"
    private static let keyLockOnScreenshot = "NotesSec_LockOnScreenshot"
    private static let keyHideOnCapture = "NotesSec_HideOnCapture"
    private static let keyEscalatingLockout = "NotesSec_EscalatingLockout"
    private static let keyIntrusionJournalEnabled = "NotesSec_IntrusionJournalEnabled"
    private static let keyIntrusionLog = "NotesSec_IntrusionLog"
    private static let keyFailCount = "NotesSec_FailCount"
    private static let keyLockoutUntil = "NotesSec_LockoutUntil"
    private static let keyLastUnlock = "NotesSec_LastUnlock"

    private struct VaultRecord: Codable {
        let salt: String
        let hash: String
        let length: Int
    }

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.keyWrongOpensDecoy) == nil {
            defaults.set(true, forKey: Self.keyWrongOpensDecoy)
        }
        if defaults.object(forKey: Self.keyPrivacyBlur) == nil {
            defaults.set(true, forKey: Self.keyPrivacyBlur)
        }
        if defaults.object(forKey: Self.keyBiometrics) == nil {
            defaults.set(false, forKey: Self.keyBiometrics)
        }
        if defaults.object(forKey: Self.keyStealthLaunch) == nil {
            defaults.set(false, forKey: Self.keyStealthLaunch)
        }
        if defaults.object(forKey: Self.keyHideOnCapture) == nil {
            defaults.set(true, forKey: Self.keyHideOnCapture)
        }
        if defaults.object(forKey: Self.keyEscalatingLockout) == nil {
            defaults.set(true, forKey: Self.keyEscalatingLockout)
        }
        if defaults.object(forKey: Self.keyIntrusionJournalEnabled) == nil {
            defaults.set(true, forKey: Self.keyIntrusionJournalEnabled)
        }

        let existingRecord = Self.readVaultRecordStatic()
        if defaults.object(forKey: Self.keyPasscodeEnabled) == nil {
            defaults.set(existingRecord != nil, forKey: Self.keyPasscodeEnabled)
        }

        self.isPasscodeEnabled = defaults.bool(forKey: Self.keyPasscodeEnabled)
        self.appearanceMode = NotesAppearanceMode(rawValue: defaults.string(forKey: Self.keyAppearanceMode) ?? "") ?? .auto
        self.biometricsEnabled = defaults.bool(forKey: Self.keyBiometrics)
        self.stealthLaunchIntoNotes = defaults.bool(forKey: Self.keyStealthLaunch)
        self.wrongCodeOpensDecoy = defaults.bool(forKey: Self.keyWrongOpensDecoy)
        self.autoLockDelay = NotesAutoLockDelay(rawValue: defaults.integer(forKey: Self.keyAutoLockDelay)) ?? .immediately
        self.privacyBlurEnabled = defaults.bool(forKey: Self.keyPrivacyBlur)
        self.wallpaperTheme = NotesWallpaperTheme(rawValue: defaults.string(forKey: Self.keyWallpaperTheme) ?? "") ?? .ios26Dynamic
        self.lockOnScreenshot = defaults.bool(forKey: Self.keyLockOnScreenshot)
        self.hideWhenScreenCaptured = defaults.bool(forKey: Self.keyHideOnCapture)
        self.escalatingLockoutEnabled = defaults.bool(forKey: Self.keyEscalatingLockout)
        self.intrusionJournalEnabled = defaults.bool(forKey: Self.keyIntrusionJournalEnabled)
        let storedLog = (defaults.array(forKey: Self.keyIntrusionLog) as? [Double]) ?? []
        self.intrusionLog = storedLog.map { Date(timeIntervalSince1970: $0) }
        self.consecutiveFailures = defaults.integer(forKey: Self.keyFailCount)
        let storedLockout = defaults.double(forKey: Self.keyLockoutUntil)
        if storedLockout > Date().timeIntervalSince1970 {
            self.lockoutUntil = Date(timeIntervalSince1970: storedLockout)
        }
        let storedUnlock = defaults.double(forKey: Self.keyLastUnlock)
        if storedUnlock > 0 {
            self.lastSuccessfulUnlock = Date(timeIntervalSince1970: storedUnlock)
        }

        refreshBiometricType()

        let hasDoneInitial = defaults.bool(forKey: Self.keyInitialChoiceDone)
        if let record = existingRecord {
            self.passcodeLength = max(4, min(8, record.length))
            if self.isPasscodeEnabled {
                self.gateState = self.stealthLaunchIntoNotes ? .decoyNotes : .keypadLocked
            } else {
                self.gateState = .unlocked
            }
        } else if hasDoneInitial {
            // User explicitly chose "No Passcode"
            self.isPasscodeEnabled = false
            self.passcodeLength = 4
            self.gateState = .unlocked
        } else {
            self.passcodeLength = 4
            self.gateState = .onboarding
        }

        DispatchQueue.main.async { [weak self] in
            self?.applyAppearanceToAllWindows(animated: false)
            self?.installSystemObservers()
        }
    }

    // MARK: - Screenshot / Screen Recording Protection

    private func installSystemObservers() {
        guard systemObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let shot = center.addObserver(
            forName: UIApplication.userDidTakeScreenshotNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenshotTaken()
            }
        }
        let capture = center.addObserver(
            forName: UIScreen.capturedDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshScreenCaptureState()
            }
        }
        // Voile de confidentialité : posé dès la notification système, avant le
        // rendu SwiftUI, pour que l'aperçu du sélecteur d'apps soit toujours couvert.
        let resign = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillResignActive()
            }
        }
        let active = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDidBecomeActive()
            }
        }
        systemObservers = [shot, capture, resign, active]
        refreshScreenCaptureState()
    }

    private func handleScreenshotTaken() {
        guard lockOnScreenshot, hasPasscodeConfigured, gateState == .unlocked else { return }
        lockNow(openDecoyDirectly: nil)
    }

    func refreshScreenCaptureState() {
        var captured = false
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if windowScene.screen.isCaptured {
                captured = true
                break
            }
        }
        let newValue = hideWhenScreenCaptured && captured
        if newValue != isScreenCaptured {
            withAnimation(.easeInOut(duration: 0.2)) {
                isScreenCaptured = newValue
            }
        }
    }

    // MARK: - Failed Attempts, Lockout & Intrusion Journal

    /// Seconds remaining before a new code can be typed (0 when not locked out).
    func lockoutRemaining(at date: Date = Date()) -> Int {
        guard let until = lockoutUntil else { return 0 }
        let remaining = until.timeIntervalSince(date)
        return remaining > 0 ? Int(remaining.rounded(.up)) : 0
    }

    func isLockedOut(at date: Date = Date()) -> Bool {
        lockoutRemaining(at: date) > 0
    }

    func registerFailedAttempt() {
        consecutiveFailures += 1
        let defaults = UserDefaults.standard
        defaults.set(consecutiveFailures, forKey: Self.keyFailCount)
        if intrusionJournalEnabled {
            var log = intrusionLog
            log.insert(Date(), at: 0)
            if log.count > 100 { log = Array(log.prefix(100)) }
            intrusionLog = log
            defaults.set(log.map { $0.timeIntervalSince1970 }, forKey: Self.keyIntrusionLog)
        }
        guard escalatingLockoutEnabled, !wrongCodeOpensDecoy || gateState != .keypadLocked else { return }
        let delay: TimeInterval
        switch consecutiveFailures {
        case 0..<5: delay = 0
        case 5: delay = 30
        case 6: delay = 60
        case 7: delay = 120
        case 8: delay = 300
        default: delay = 900
        }
        if delay > 0 {
            let until = Date().addingTimeInterval(delay)
            lockoutUntil = until
            defaults.set(until.timeIntervalSince1970, forKey: Self.keyLockoutUntil)
        }
    }

    func registerSuccessfulUnlock() {
        consecutiveFailures = 0
        lockoutUntil = nil
        let now = Date()
        lastSuccessfulUnlock = now
        let defaults = UserDefaults.standard
        defaults.set(0, forKey: Self.keyFailCount)
        defaults.removeObject(forKey: Self.keyLockoutUntil)
        defaults.set(now.timeIntervalSince1970, forKey: Self.keyLastUnlock)
    }

    /// Failed attempts recorded since the last successful unlock.
    var failedAttemptsSinceLastUnlock: Int {
        guard let last = lastSuccessfulUnlock else { return intrusionLog.count }
        return intrusionLog.filter { $0 > last }.count
    }

    func clearIntrusionLog() {
        intrusionLog = []
        UserDefaults.standard.removeObject(forKey: Self.keyIntrusionLog)
    }

    var hasPasscodeConfigured: Bool {
        isPasscodeEnabled && loadVaultRecord() != nil
    }

    // MARK: - Global Window Appearance (Auto / Clair / Sombre)

    func applyAppearanceToAllWindows(animated: Bool = false) {
        let targetStyle = appearanceMode.uiUserInterfaceStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if animated {
                    UIView.transition(with: window, duration: 0.22, options: .transitionCrossDissolve) {
                        window.overrideUserInterfaceStyle = targetStyle
                    }
                } else {
                    window.overrideUserInterfaceStyle = targetStyle
                }
            }
        }
    }

    func refreshBiometricType() {
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) {
            switch ctx.biometryType {
            case .faceID:
                biometricTypeString = "Face ID"
            case .touchID:
                biometricTypeString = "Touch ID"
            default:
                biometricTypeString = "Biométrie"
            }
        } else {
            biometricTypeString = "Face ID"
        }
    }

    func canUseBiometrics() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    // MARK: - Passcode Management & Optional No-Passcode Mode

    func skipPasscodeAndContinue() {
        UserDefaults.standard.set(true, forKey: Self.keyInitialChoiceDone)
        isPasscodeEnabled = false
        clearStoredVaultRecord()
        let impact = UIImpactFeedbackGenerator(style: .medium)
        impact.impactOccurred()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
            gateState = .unlocked
        }
    }

    func disablePasscodeProtection() {
        UserDefaults.standard.set(true, forKey: Self.keyInitialChoiceDone)
        isPasscodeEnabled = false
        biometricsEnabled = false
        clearStoredVaultRecord()
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
            gateState = .unlocked
        }
    }

    func saveNewPasscode(_ digits: String) -> Bool {
        let filtered = digits.filter(\.isNumber)
        guard (4...8).contains(filtered.count) else { return false }

        let salt = UUID().uuidString + "-" + String(UInt64.random(in: 100_000...999_999_999))
        let hash = Self.sha256Hex(salt: salt, code: filtered)
        let record = VaultRecord(salt: salt, hash: hash, length: filtered.count)

        saveVaultRecord(record)
        self.passcodeLength = filtered.count
        self.isPasscodeEnabled = true
        UserDefaults.standard.set(true, forKey: Self.keyInitialChoiceDone)
        return true
    }

    func verifyPasscode(_ candidate: String) -> Bool {
        guard let record = loadVaultRecord() else { return false }
        let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == record.length, clean.allSatisfy(\.isNumber) else { return false }
        let candidateHash = Self.sha256Hex(salt: record.salt, code: clean)
        return candidateHash == record.hash
    }

    func evaluateKeypadSubmission(_ code: String) -> Bool {
        if isLockedOut() {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        if verifyPasscode(code) {
            registerSuccessfulUnlock()
            let gen = UINotificationFeedbackGenerator()
            gen.notificationOccurred(.success)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                gateState = .unlocked
            }
            return true
        } else {
            registerFailedAttempt()
            if wrongCodeOpensDecoy {
                let gen = UIImpactFeedbackGenerator(style: .light)
                gen.impactOccurred()
                withAnimation(.easeInOut(duration: 0.25)) {
                    gateState = .decoyNotes
                }
            } else {
                let gen = UINotificationFeedbackGenerator()
                gen.notificationOccurred(.error)
            }
            return false
        }
    }

    func checkSecretUnlockFromNotesSearch(_ query: String) -> Bool {
        guard isPasscodeEnabled else { return false }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if verifyPasscode(trimmed) {
            registerSuccessfulUnlock()
            unlockFromDecoy()
            return true
        }
        return false
    }

    func checkAndStripSecretTokenInNote(_ text: String) -> String? {
        guard isPasscodeEnabled, let record = loadVaultRecord() else { return nil }
        let targetLen = record.length + 1
        guard text.count >= targetLen else { return nil }

        if text.hasSuffix("=") {
            let withoutEq = String(text.dropLast())
            let suffixDigits = String(withoutEq.suffix(record.length))
            if suffixDigits.count == record.length,
               suffixDigits.allSatisfy(\.isNumber),
               verifyPasscode(suffixDigits) {
                registerSuccessfulUnlock()
                let stripped = String(withoutEq.dropLast(record.length))
                unlockFromDecoy()
                return stripped
            }
        }
        return nil
    }

    func unlockFromDecoy() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
        withAnimation(.spring(response: 0.44, dampingFraction: 0.82)) {
            gateState = .unlocked
        }
    }

    func completeOnboarding(withPasscode code: String, enableBiometrics: Bool) {
        guard saveNewPasscode(code) else { return }
        self.biometricsEnabled = enableBiometrics
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
        withAnimation(.spring(response: 0.44, dampingFraction: 0.84)) {
            self.gateState = .unlocked
        }
    }

    func openLocalNotesScratchpad() {
        lockNow(openDecoyDirectly: true)
    }

    func lockNow(openDecoyDirectly: Bool? = nil) {
        let impact = UIImpactFeedbackGenerator(style: .medium)
        impact.impactOccurred()
        if !hasPasscodeConfigured {
            // Even without passcode, allow opening local Notes pad if explicitly requested
            if openDecoyDirectly == true {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
                    gateState = .decoyNotes
                }
            }
            return
        }
        let useDecoy = openDecoyDirectly ?? stealthLaunchIntoNotes
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
            gateState = useDecoy ? .decoyNotes : .keypadLocked
        }
    }

    func authenticateWithBiometrics() async -> Bool {
        guard biometricsEnabled, hasPasscodeConfigured, !isPerformingBiometricAuth else { return false }
        let context = LAContext()
        context.localizedCancelTitle = "Utiliser le code"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }

        isPerformingBiometricAuth = true
        defer { isPerformingBiometricAuth = false }

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Déverrouiller Note's"
            )
            if success {
                registerSuccessfulUnlock()
                let gen = UINotificationFeedbackGenerator()
                gen.notificationOccurred(.success)
                withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                    gateState = .unlocked
                }
                return true
            }
        } catch {}
        return false
    }

    // MARK: - Scene Phase & Multitasking Privacy

    /// Voile flouté ajouté directement à la fenêtre (au-dessus des feuilles et
    /// écrans présentés), avec ou sans code secret.
    func showPrivacyCover() {
        for window in privacyCoverHostWindows() {
            let cover: NotesPrivacyCoverView
            if let existing = window.subviews.compactMap({ $0 as? NotesPrivacyCoverView }).first {
                cover = existing
            } else {
                cover = NotesPrivacyCoverView(frame: window.bounds)
                cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                window.addSubview(cover)
            }
            cover.frame = window.bounds
            window.bringSubviewToFront(cover)
        }
    }

    func hidePrivacyCover() {
        for window in privacyCoverHostWindows() {
            for cover in window.subviews.compactMap({ $0 as? NotesPrivacyCoverView }) {
                cover.removeFromSuperview()
            }
        }
    }

    private func privacyCoverHostWindows() -> [UIWindow] {
        var windows: [UIWindow] = []
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.windowLevel == .normal {
                windows.append(window)
            }
        }
        return windows
    }

    private func handleWillResignActive() {
        guard privacyBlurEnabled, gateState == .unlocked, !isPerformingBiometricAuth else { return }
        if !showPrivacyBlur {
            showPrivacyBlur = true
        }
        showPrivacyCover()
    }

    private func handleDidBecomeActive() {
        if showPrivacyBlur {
            showPrivacyBlur = false
        }
        hidePrivacyCover()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        applyAppearanceToAllWindows(animated: false)
        switch phase {
        case .active:
            withAnimation(.easeOut(duration: 0.18)) {
                showPrivacyBlur = false
            }
            hidePrivacyCover()
            if hasPasscodeConfigured, let bgDate = backgroundEnteredDate {
                backgroundEnteredDate = nil
                if gateState == .unlocked && autoLockDelay != .never {
                    let elapsed = Date().timeIntervalSince(bgDate)
                    if elapsed >= TimeInterval(autoLockDelay.rawValue) {
                        gateState = stealthLaunchIntoNotes ? .decoyNotes : .keypadLocked
                    }
                }
            }
        case .inactive:
            if privacyBlurEnabled && gateState == .unlocked && !isPerformingBiometricAuth {
                showPrivacyBlur = true
                showPrivacyCover()
            }
        case .background:
            if privacyBlurEnabled && gateState == .unlocked {
                showPrivacyBlur = true
                showPrivacyCover()
            }
            if hasPasscodeConfigured && gateState == .unlocked {
                backgroundEnteredDate = Date()
                if autoLockDelay == .immediately {
                    gateState = stealthLaunchIntoNotes ? .decoyNotes : .keypadLocked
                }
            }
        @unknown default:
            break
        }
    }

    // MARK: - Keychain + Protected File Persistence

    private static func sha256Hex(salt: String, code: String) -> String {
        let data = Data("\(salt)::\(code)::notes_v1".utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static var fallbackVaultURLStatic: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("NotesSecurityVault", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            var mutableDir = dir
            try? mutableDir.setResourceValues(rv)
        }
        return dir.appendingPathComponent(fallbackVaultFile)
    }

    private func saveVaultRecord(_ record: VaultRecord) {
        if let encoded = try? PropertyListEncoder().encode(record) {
            let deleteQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.keychainService,
                kSecAttrAccount as String: Self.keychainAccountHash
            ]
            SecItemDelete(deleteQuery as CFDictionary)

            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.keychainService,
                kSecAttrAccount as String: Self.keychainAccountHash,
                kSecValueData as String: encoded,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            SecItemAdd(addQuery as CFDictionary, nil)

            if let fileURL = Self.fallbackVaultURLStatic {
                try? encoded.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }

    private func clearStoredVaultRecord() {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccountHash
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        if let fileURL = Self.fallbackVaultURLStatic {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func loadVaultRecord() -> VaultRecord? {
        Self.readVaultRecordStatic()
    }

    private static func readVaultRecordStatic() -> VaultRecord? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccountHash,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess,
           let data = item as? Data,
           let record = try? PropertyListDecoder().decode(VaultRecord.self, from: data) {
            return record
        }

        if let fileURL = fallbackVaultURLStatic,
           let data = try? Data(contentsOf: fileURL),
           let record = try? PropertyListDecoder().decode(VaultRecord.self, from: data) {
            return record
        }
        return nil
    }
}

// MARK: - Voile de confidentialité multitâche

/// Voile flouté ajouté à la fenêtre dès que Note's perd le premier plan.
/// Il couvre tout, y compris les feuilles et les écrans présentés, pour que
/// l'aperçu du sélecteur d'apps ne montre jamais le contenu.
final class NotesPrivacyCoverView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.systemBackground.withAlphaComponent(0.55)
        isUserInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Note's masqué"

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.isUserInteractionEnabled = false
        addSubview(blur)

        let icon = UIImageView(image: UIImage(systemName: "note.text"))
        icon.tintColor = UIColor(red: 0.96, green: 0.58, blue: 0.08, alpha: 1)
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 44).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let label = UILabel()
        label.text = "Note's"
        label.font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        label.textColor = .label
        label.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

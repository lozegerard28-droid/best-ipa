//
//  PasscodeLockView.swift
//  Note's
//
//  iOS 26 Circular Glass Passcode Keypad (100% Round Buttons from Frame 0 + Optional No-Passcode Mode)
//

import Combine
import SwiftUI
import UIKit

enum PasscodeViewMode {
    case onboardingSetup
    case standardLock
    case unlockFromDecoy(onUnlocked: () -> Void)
    case changePasscode(onFinished: () -> Void)
    case enableNewPasscode(onFinished: () -> Void)
    case disablePasscodeConfirm(onDisabled: () -> Void)
}

struct PasscodeLockView: View {
    let mode: PasscodeViewMode
    @ObservedObject private var security = NotesSecurityManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var digits: String = ""
    @State private var firstDraftCode: String = ""
    @State private var setupStep: SetupStep = .chooseLengthAndCode
    @State private var selectedOnboardingLength: Int = 4
    @State private var enableBiometricsToggle: Bool = true
    @State private var statusSubtitle: String = ""
    @State private var shakeOffset: CGFloat = 0
    @State private var didTriggerAutoBiometric = false
    @State private var now = Date()

    private let lockoutTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private enum SetupStep {
        case verifyCurrent
        case chooseLengthAndCode
        case confirmCode
    }

    private let keypadRows: [[(digit: String, letters: String)]] = [
        [("1", ""), ("2", "ABC"), ("3", "DEF")],
        [("4", "GHI"), ("5", "JKL"), ("6", "MNO")],
        [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")]
    ]

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height && geo.size.height < 600
            let key = keypadButtonSize(for: geo.size, landscape: landscape)
            ZStack {
                backgroundLayer(width: geo.size.width)

                if landscape {
                    HStack(spacing: 28) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 6)
                            headerBlock(compact: true)
                            lengthPickerBlock
                            dotsRow
                            biometricToggleBlock
                            skipPasscodeButton
                            Spacer(minLength: 6)
                        }
                        .frame(maxWidth: .infinity)

                        keypadGrid(size: key)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 24)
                } else {
                    VStack(spacing: 0) {
                        Spacer(minLength: 12)
                        headerBlock(compact: geo.size.height < 600)
                        lengthPickerBlock
                        dotsRow
                        biometricToggleBlock
                        Spacer(minLength: 6)
                        keypadGrid(size: key)
                            .padding(.bottom, 16)
                        skipPasscodeButton
                        Spacer(minLength: 10)
                    }
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear {
            configureInitialMode()
        }
        .onReceive(lockoutTimer) { date in
            if let until = security.lockoutUntil, until.timeIntervalSince(date) > -2 {
                now = date
            }
        }
    }

    // MARK: - Adaptive Layout Blocks

    /// Keypad key diameter that fits every device (iPhone SE 1st gen → iPad Pro 13", portrait or landscape).
    private func keypadButtonSize(for size: CGSize, landscape: Bool) -> CGFloat {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let maxKey: CGFloat = isPad ? 92 : 80
        let byWidth: CGFloat
        let byHeight: CGFloat
        if landscape {
            byWidth = (size.width / 2 - 24 - 2 * 22) / 3
            byHeight = (size.height - 32 - 3 * 12) / 4
        } else {
            byWidth = (min(size.width, 560) - 48 - 2 * 24) / 3
            byHeight = (size.height * 0.52 - 3 * 14) / 4
        }
        return max(52, min(maxKey, byWidth, byHeight))
    }

    private func backgroundLayer(width: CGFloat) -> some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        Color(red: 0.06, green: 0.07, blue: 0.11),
                        Color(red: 0.10, green: 0.10, blue: 0.15),
                        Color(red: 0.04, green: 0.05, blue: 0.08)
                    ]
                    : [
                        Color(red: 0.97, green: 0.96, blue: 0.94),
                        Color(red: 0.94, green: 0.95, blue: 0.98),
                        Color(red: 0.96, green: 0.94, blue: 0.91)
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            Circle()
                .fill(Color.orange.opacity(colorScheme == .dark ? 0.15 : 0.13))
                .frame(width: min(width * 0.75, 380), height: min(width * 0.75, 380))
                .blur(radius: 75)
                .offset(y: -240)
        }
    }

    private func headerBlock(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 10) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: compact ? 44 : 52, height: compact ? 44 : 52)
                    .overlay(
                        Circle()
                            .stroke(Color.primary.opacity(0.10), lineWidth: 0.7)
                    )
                Image(systemName: isLockedOutNow ? "hourglass" : headerIconName)
                    .font(.system(size: compact ? 18 : 21, weight: .semibold))
                    .foregroundColor(Color(red: 0.98, green: 0.56, blue: 0.06))
            }

            Text(headerTitle.loc)
                .font(.system(size: compact ? 19 : 21, weight: .bold, design: .rounded))
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)

            Text(effectiveSubtitle.loc)
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(isLockedOutNow ? .orange : .secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 34)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var lengthPickerBlock: some View {
        if isChoosingNewLength {
            HStack(spacing: 8) {
                ForEach([4, 6, 8], id: \.self) { len in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedOnboardingLength = len
                        digits = ""
                    } label: {
                        Text("\(len) chiffres")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(selectedOnboardingLength == len
                                          ? Color(red: 0.98, green: 0.56, blue: 0.06)
                                          : Color.primary.opacity(0.08))
                            )
                            .foregroundColor(selectedOnboardingLength == len ? .white : .primary)
                    }
                }
            }
            .padding(.top, 14)
        }
    }

    private var dotsRow: some View {
        HStack(spacing: targetCodeLength > 6 ? 12 : 16) {
            ForEach(0..<targetCodeLength, id: \.self) { index in
                let filled = index < digits.count
                Circle()
                    .fill(filled ? Color.primary : Color.clear)
                    .frame(width: 13, height: 13)
                    .overlay(
                        Circle()
                            .stroke(Color.primary.opacity(filled ? 1.0 : 0.35), lineWidth: 1.5)
                    )
                    .scaleEffect(filled ? 1.08 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.65), value: digits.count)
            }
        }
        .offset(x: shakeOffset)
        .padding(.vertical, 20)
    }

    @ViewBuilder
    private var biometricToggleBlock: some View {
        if isSettingNewCodeWithBiometricsOption, security.canUseBiometrics() {
            Toggle(isOn: $enableBiometricsToggle) {
                Label("Activer \(security.biometricTypeString)", systemImage: security.biometricTypeString == "Touch ID" ? "touchid" : "faceid")
                    .font(.system(size: 13.5, weight: .medium))
            }
            .tint(Color(red: 0.98, green: 0.56, blue: 0.06))
            .frame(maxWidth: 360)
            .padding(.horizontal, 48)
            .padding(.bottom, 10)
        }
    }

    private func keypadGrid(size: CGFloat) -> some View {
        let hSpacing = max(14, size * 0.30)
        let vSpacing = max(10, size * 0.18)
        return VStack(spacing: vSpacing) {
            ForEach(0..<keypadRows.count, id: \.self) { rIdx in
                HStack(spacing: hSpacing) {
                    ForEach(keypadRows[rIdx], id: \.digit) { item in
                        RoundKeypadDigitButton(
                            digit: item.digit,
                            letters: item.letters,
                            size: size
                        ) {
                            handleDigitTap(item.digit)
                        }
                    }
                }
            }

            HStack(spacing: hSpacing) {
                if shouldShowBiometricButton {
                    RoundKeypadActionButton(
                        systemImage: security.biometricTypeString == "Touch ID" ? "touchid" : "faceid",
                        size: size
                    ) {
                        Task {
                            let ok = await security.authenticateWithBiometrics()
                            if ok {
                                if case .unlockFromDecoy(let cb) = mode { cb() }
                                if case .disablePasscodeConfirm(let cb) = mode {
                                    security.disablePasscodeProtection()
                                    cb()
                                }
                            }
                        }
                    }
                } else {
                    Color.clear.frame(width: size, height: size)
                }

                RoundKeypadDigitButton(digit: "0", letters: "", size: size) {
                    handleDigitTap("0")
                }

                if !digits.isEmpty {
                    RoundKeypadActionButton(systemImage: "delete.left.fill", size: size) {
                        handleDeleteTap()
                    }
                } else {
                    Color.clear.frame(width: size, height: size)
                }
            }
        }
        .opacity(isLockedOutNow ? 0.45 : 1.0)
        .allowsHitTesting(!isLockedOutNow)
    }

    @ViewBuilder
    private var skipPasscodeButton: some View {
        // Option to skip passcode completely during Onboarding!
        if case .onboardingSetup = mode {
            Button {
                security.skipPasscodeAndContinue()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Continuer sans code secret")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                }
                .foregroundColor(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.bottom, 16)
        }
    }

    /// True when the escalating lockout applies to the current mode.
    private var isLockedOutNow: Bool {
        guard modeVerifiesExistingCode else { return false }
        return security.lockoutRemaining(at: now) > 0
    }

    private var modeVerifiesExistingCode: Bool {
        switch mode {
        case .standardLock, .unlockFromDecoy, .disablePasscodeConfirm:
            return true
        case .changePasscode:
            return setupStep == .verifyCurrent
        default:
            return false
        }
    }

    // MARK: - Computed Helpers

    private var isSettingNewCodeWithBiometricsOption: Bool {
        switch mode {
        case .onboardingSetup, .enableNewPasscode:
            return true
        default:
            return false
        }
    }

    private var isChoosingNewLength: Bool {
        switch mode {
        case .onboardingSetup, .enableNewPasscode:
            return setupStep == .chooseLengthAndCode
        case .changePasscode:
            return setupStep == .chooseLengthAndCode
        default:
            return false
        }
    }

    private var targetCodeLength: Int {
        switch mode {
        case .onboardingSetup, .enableNewPasscode:
            return selectedOnboardingLength
        case .changePasscode:
            return setupStep == .verifyCurrent ? security.passcodeLength : selectedOnboardingLength
        case .standardLock, .unlockFromDecoy, .disablePasscodeConfirm:
            return security.passcodeLength
        }
    }

    private var shouldShowBiometricButton: Bool {
        switch mode {
        case .standardLock, .unlockFromDecoy, .disablePasscodeConfirm:
            return security.biometricsEnabled && security.canUseBiometrics()
        default:
            return false
        }
    }

    private var headerIconName: String {
        switch mode {
        case .onboardingSetup, .enableNewPasscode:
            return "lock.shield.fill"
        case .changePasscode:
            return "key.fill"
        case .disablePasscodeConfirm:
            return "lock.open.fill"
        default:
            return "lock.fill"
        }
    }

    private var headerTitle: String {
        switch mode {
        case .onboardingSetup:
            return setupStep == .confirmCode ? "Confirmez le code" : "Bienvenue dans Note's"
        case .enableNewPasscode:
            return setupStep == .confirmCode ? "Confirmez le code" : "Activer un code secret"
        case .changePasscode:
            switch setupStep {
            case .verifyCurrent: return "Code actuel"
            case .chooseLengthAndCode: return "Nouveau code secret"
            case .confirmCode: return "Confirmez le nouveau code"
            }
        case .disablePasscodeConfirm:
            return "Désactiver le code"
        case .standardLock, .unlockFromDecoy:
            return "Saisissez le code"
        }
    }

    private var effectiveSubtitle: String {
        if isLockedOutNow {
            let remaining = security.lockoutRemaining(at: now)
            if remaining >= 60 {
                let minutes = (remaining + 59) / 60
                return "Trop de tentatives. Réessayez dans \(minutes) min."
            }
            return "Trop de tentatives. Réessayez dans \(remaining) s."
        }
        if !statusSubtitle.isEmpty { return statusSubtitle }
        switch mode {
        case .onboardingSetup:
            return setupStep == .confirmCode
                ? "Saisissez une seconde fois votre code secret."
                : "Créez un code secret pour activer le leurre Quart d'Heure Maths, ou continuez librement sans code."
        case .enableNewPasscode:
            return setupStep == .confirmCode
                ? "Saisissez à nouveau le code choisi."
                : "Choisissez un code à 4, 6 ou 8 chiffres pour protéger Note's."
        case .changePasscode:
            switch setupStep {
            case .verifyCurrent: return "Entrez votre code secret actuel."
            case .chooseLengthAndCode: return "Choisissez votre nouveau code secret."
            case .confirmCode: return "Confirmez votre nouveau code secret."
            }
        case .disablePasscodeConfirm:
            return "Entrez votre code actuel pour désactiver le verrouillage."
        case .standardLock, .unlockFromDecoy:
            return "Entrez vos \(security.passcodeLength) chiffres pour continuer"
        }
    }

    // MARK: - Actions

    private func configureInitialMode() {
        switch mode {
        case .onboardingSetup, .enableNewPasscode:
            setupStep = .chooseLengthAndCode
            selectedOnboardingLength = 4
        case .changePasscode:
            setupStep = .verifyCurrent
            selectedOnboardingLength = security.passcodeLength
        case .disablePasscodeConfirm:
            setupStep = .verifyCurrent
        case .standardLock:
            if !didTriggerAutoBiometric && security.biometricsEnabled {
                didTriggerAutoBiometric = true
                Task {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    _ = await security.authenticateWithBiometrics()
                }
            }
        case .unlockFromDecoy(let onUnlocked):
            if !didTriggerAutoBiometric && security.biometricsEnabled {
                didTriggerAutoBiometric = true
                Task {
                    let ok = await security.authenticateWithBiometrics()
                    if ok { onUnlocked() }
                }
            }
        }
    }

    private func handleDigitTap(_ digit: String) {
        if isLockedOutNow {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            triggerShake()
            return
        }
        guard digits.count < targetCodeLength else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        statusSubtitle = ""
        digits.append(digit)

        if digits.count == targetCodeLength {
            let submitted = digits
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                processCompletedEntry(submitted)
            }
        }
    }

    private func handleDeleteTap() {
        guard !digits.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        digits.removeLast()
    }

    private func triggerShake() {
        withAnimation(.linear(duration: 0.06)) { shakeOffset = -12 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            withAnimation(.linear(duration: 0.06)) { shakeOffset = 12 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.linear(duration: 0.06)) { shakeOffset = -8 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { shakeOffset = 0 }
        }
    }

    private func processCompletedEntry(_ code: String) {
        switch mode {
        case .onboardingSetup:
            if setupStep == .chooseLengthAndCode {
                firstDraftCode = code
                digits = ""
                withAnimation(.easeInOut(duration: 0.2)) { setupStep = .confirmCode }
            } else {
                if code == firstDraftCode {
                    security.completeOnboarding(
                        withPasscode: code,
                        enableBiometrics: enableBiometricsToggle && security.canUseBiometrics()
                    )
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    triggerShake()
                    digits = ""
                    setupStep = .chooseLengthAndCode
                    statusSubtitle = "Les deux codes ne correspondent pas."
                }
            }

        case .enableNewPasscode(let onFinished):
            if setupStep == .chooseLengthAndCode {
                firstDraftCode = code
                digits = ""
                withAnimation(.easeInOut(duration: 0.2)) { setupStep = .confirmCode }
            } else {
                if code == firstDraftCode {
                    _ = security.saveNewPasscode(code)
                    security.biometricsEnabled = enableBiometricsToggle && security.canUseBiometrics()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onFinished()
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    triggerShake()
                    digits = ""
                    setupStep = .chooseLengthAndCode
                    statusSubtitle = "Les codes ne correspondent pas."
                }
            }

        case .disablePasscodeConfirm(let onDisabled):
            if security.verifyPasscode(code) {
                security.registerSuccessfulUnlock()
                security.disablePasscodeProtection()
                onDisabled()
            } else {
                security.registerFailedAttempt()
                now = Date()
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                triggerShake()
                digits = ""
                statusSubtitle = "Code incorrect."
            }

        case .changePasscode(let onFinished):
            switch setupStep {
            case .verifyCurrent:
                if security.verifyPasscode(code) {
                    security.registerSuccessfulUnlock()
                    digits = ""
                    withAnimation { setupStep = .chooseLengthAndCode }
                } else {
                    security.registerFailedAttempt()
                    now = Date()
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    triggerShake()
                    digits = ""
                    statusSubtitle = "Code actuel incorrect."
                }
            case .chooseLengthAndCode:
                firstDraftCode = code
                digits = ""
                withAnimation { setupStep = .confirmCode }
            case .confirmCode:
                if code == firstDraftCode {
                    _ = security.saveNewPasscode(code)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onFinished()
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    triggerShake()
                    digits = ""
                    setupStep = .chooseLengthAndCode
                    statusSubtitle = "Les codes ne correspondent pas."
                }
            }

        case .standardLock:
            let unlocked = security.evaluateKeypadSubmission(code)
            if !unlocked {
                digits = ""
                now = Date()
                if !security.wrongCodeOpensDecoy {
                    triggerShake()
                    statusSubtitle = "Code incorrect"
                }
            }

        case .unlockFromDecoy(let onUnlocked):
            if security.verifyPasscode(code) {
                security.registerSuccessfulUnlock()
                security.unlockFromDecoy()
                onUnlocked()
            } else {
                security.registerFailedAttempt()
                now = Date()
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                triggerShake()
                digits = ""
                statusSubtitle = "Code incorrect"
            }
        }
    }
}

// MARK: - 100% Circular Frame-0 Keypad Buttons

private struct RoundKeypadDigitButton: View {
    let digit: String
    let letters: String
    var size: CGFloat = 76
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(digit)
                    .font(.system(size: size * 0.42, weight: .regular, design: .rounded))
                    .foregroundColor(.primary)
                if !letters.isEmpty {
                    Text(letters)
                        .font(.system(size: max(7.5, size * 0.125), weight: .bold))
                        .tracking(size < 64 ? 1.0 : 1.6)
                        .foregroundColor(.secondary)
                        .padding(.top, -2)
                }
            }
            .frame(width: size, height: size)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.45),
                                Color.primary.opacity(0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            )
            .clipShape(Circle())
            .contentShape(Circle())
        }
        .buttonStyle(KeypadCirclePressStyle())
    }
}

private struct RoundKeypadActionButton: View {
    let systemImage: String
    var size: CGFloat = 76
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.30, weight: .medium))
                .foregroundColor(.primary)
                .frame(width: size, height: size)
                .background(Color.primary.opacity(0.05), in: Circle())
                .clipShape(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(KeypadCirclePressStyle())
    }
}

private struct KeypadCirclePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .brightness(configuration.isPressed ? 0.08 : 0.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

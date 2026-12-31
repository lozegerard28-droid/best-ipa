//
//  NotesParentalControlViews.swift
//  Note's
//
//  Écrans du contrôle parental : pavé numérique du code parent, réglages
//  complets, apps et limites, statistiques, historique, écran de
//  verrouillage et demandes de temps supplémentaire.
//

import SwiftUI
import UIKit

// MARK: - Icônes de ligne

struct NotesParentalRowLabel: View {
    let icon: String
    let color: Color
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .font(.system(size: 16))
                .foregroundColor(.primary)
        }
    }
}

// MARK: - Pavé numérique du code parent

struct NotesParentalPINPad: View {
    let title: String
    let subtitle: String
    var errorText: String? = nil
    var isLocked: Bool = false
    var onSubmit: (String) -> Void
    var onCancel: (() -> Void)? = nil

    @State private var code: String = ""

    private let rows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["", "0", "⌫"]
    ]

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                ForEach(0..<8, id: \.self) { index in
                    Circle()
                        .fill(index < code.count ? Color.primary : Color.primary.opacity(0.15))
                        .frame(width: 11, height: 11)
                }
            }
            .padding(.top, 2)

            if let errorText {
                Text(errorText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 12) {
                ForEach(rows.indices, id: \.self) { rowIndex in
                    HStack(spacing: 16) {
                        ForEach(rows[rowIndex].indices, id: \.self) { colIndex in
                            pinKey(rows[rowIndex][colIndex])
                        }
                    }
                }
            }
            .opacity(isLocked ? 0.4 : 1)
            .allowsHitTesting(!isLocked)

            HStack(spacing: 12) {
                if let onCancel {
                    Button(action: onCancel) {
                        Text("Annuler")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    let submitted = code
                    code = ""
                    UISelectionFeedbackGenerator().selectionChanged()
                    onSubmit(submitted)
                } label: {
                    Text("Valider")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            (code.count >= 4 && !isLocked) ? NotesPalette.accentGradient : LinearGradient(colors: [Color.gray.opacity(0.45), Color.gray.opacity(0.45)], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(code.count < 4 || isLocked)
            }
            .padding(.top, 4)
            .frame(maxWidth: 300)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func pinKey(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear.frame(width: 68, height: 68)
        } else if key == "⌫" {
            Button {
                if !code.isEmpty {
                    code.removeLast()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } label: {
                Image(systemName: "delete.left.fill")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(.primary.opacity(0.8))
                    .frame(width: 68, height: 68)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        } else {
            Button {
                guard code.count < 8 else { return }
                code.append(key)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Text(key)
                    .font(.system(size: 27, weight: .medium, design: .rounded))
                    .foregroundColor(.primary)
                    .frame(width: 68, height: 68)
                    .background(Color.primary.opacity(0.07), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Feuille de demande du code parent (vérification).
struct NotesParentalPINPromptSheet: View {
    let title: String
    let subtitle: String
    let onSuccess: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var parental = NotesParentalControlManager.shared
    @State private var errorText: String? = nil

    private var isLocked: Bool { parental.pinLockoutRemaining > 0 }

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()
                ScrollView {
                    NotesParentalPINPad(
                        title: title,
                        subtitle: subtitle,
                        errorText: effectiveError,
                        isLocked: isLocked,
                        onSubmit: { code in verify(code) }
                    )
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Code parent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annuler") { onCancel() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var effectiveError: String? {
        if parental.pinLockoutRemaining > 0 {
            return "Trop d'essais. Réessaie dans \(parental.pinLockoutRemaining) s."
        }
        return errorText
    }

    private func verify(_ code: String) {
        switch parental.verifyParentPIN(code) {
        case .ok:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            errorText = nil
            onSuccess()
        case .wrong:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            errorText = "Code parent incorrect. Réessaie."
        case .lockedOut(let seconds):
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            errorText = "Trop d'essais. Réessaie dans \(seconds) s."
        case .notConfigured:
            errorText = "Aucun code parent n'est configuré."
        }
    }
}

/// Création ou modification du code parent (saisie puis confirmation).
struct NotesParentalPINSetupSheet: View {
    var title: String = "Code parent"
    var subtitle: String = "Choisis un code de 4 à 8 chiffres. Il protège le contrôle parental et permet de déverrouiller."
    let onDone: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var parental = NotesParentalControlManager.shared
    @State private var firstCode: String? = nil
    @State private var errorText: String? = nil

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()
                ScrollView {
                    Group {
                        if firstCode == nil {
                            NotesParentalPINPad(
                                title: "Choisis un code parent",
                                subtitle: subtitle,
                                errorText: errorText,
                                onSubmit: { code in
                                    firstCode = code
                                    errorText = nil
                                }
                            )
                        } else {
                            NotesParentalPINPad(
                                title: "Confirme le code parent",
                                subtitle: "Saisis le même code une seconde fois.",
                                errorText: errorText,
                                onSubmit: { code in confirm(code) }
                            )
                        }
                    }
                    .id(firstCode == nil ? "step1" : "step2")
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annuler") { onCancel() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func confirm(_ code: String) {
        guard let first = firstCode else { return }
        if code != first {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            errorText = "Les deux codes ne sont pas identiques. Recommence."
            firstCode = nil
            return
        }
        if parental.setParentPIN(code) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            firstCode = nil
            errorText = nil
            onDone()
        } else {
            errorText = "Code invalide : il faut entre 4 et 8 chiffres."
            firstCode = nil
        }
    }
}

// MARK: - Autorisation d'action protégée

final class NotesParentalAuthRequest: ObservableObject, Identifiable {
    let id = UUID()
    let action: NotesParentalProtectedAction
    private var continuation: CheckedContinuation<Bool, Never>?
    private var resolved = false

    init(action: NotesParentalProtectedAction, continuation: CheckedContinuation<Bool, Never>) {
        self.action = action
        self.continuation = continuation
    }

    func resolve(_ allowed: Bool) {
        guard !resolved else { return }
        resolved = true
        let c = continuation
        continuation = nil
        c?.resume(returning: allowed)
    }
}

struct NotesParentalAuthorizeSheet: View {
    @ObservedObject var request: NotesParentalAuthRequest
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var errorText: String? = nil

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(spacing: 8) {
                            Image(systemName: request.action.icon)
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 56, height: 56)
                                .background(Color.orange, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            Text(request.action.title)
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .multilineTextAlignment(.center)
                            Text(request.action.subtitle)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 6)

                        NotesParentalPINPad(
                            title: "Code parent requis",
                            subtitle: "Entre le code parent pour continuer.",
                            errorText: effectiveError,
                            isLocked: parental.pinLockoutRemaining > 0,
                            onSubmit: { code in verify(code) },
                            onCancel: { cancel() }
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Contrôle parental")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .interactiveDismissDisabled(true)
    }

    private var effectiveError: String? {
        if parental.pinLockoutRemaining > 0 {
            return "Trop d'essais. Réessaie dans \(parental.pinLockoutRemaining) s."
        }
        return errorText
    }

    private func verify(_ code: String) {
        switch parental.verifyParentPIN(code) {
        case .ok:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            parental.finishAuthorization(request, allowed: true)
            presentationMode.wrappedValue.dismiss()
        case .wrong:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            errorText = "Code parent incorrect. Réessaie."
        case .lockedOut(let seconds):
            errorText = "Trop d'essais. Réessaie dans \(seconds) s."
        case .notConfigured:
            errorText = "Aucun code parent n'est configuré."
        }
    }

    private func cancel() {
        parental.finishAuthorization(request, allowed: false)
        presentationMode.wrappedValue.dismiss()
    }
}

// MARK: - Demande de temps supplémentaire

struct NotesParentalRequestSheet: View {
    let appName: String
    let onSent: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var parental = NotesParentalControlManager.shared
    @State private var minutes = 15
    @State private var reason = ""
    @Environment(\.presentationMode) private var presentationMode

    private let options = [10, 15, 20, 30, 45, 60]

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Picker("Temps demandé", selection: $minutes) {
                        ForEach(options, id: \.self) { value in
                            Text("+\(value) min").tag(value)
                        }
                    }
                } header: {
                    Text("Temps supplémentaire")
                }

                Section {
                    TextField("Devoirs, besoin, autre…", text: $reason)
                } header: {
                    Text("Raison (facultatif)")
                }

                Section {
                    Button {
                        parental.requestExtraTime(minutes: minutes, appName: appName, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines))
                        onSent()
                    } label: {
                        Text("Envoyer la demande")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                } footer: {
                    Text("Un parent doit accepter la demande. Sans serveur parent, elle reste sur cet iPhone ; si ce téléphone est connecté au serveur parent, la demande est envoyée au téléphone parent.")
                }
            }
            .navigationTitle("Demander du temps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annuler") { onCancel() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - Entrée du contrôle parental (demande le code parent)

struct NotesParentalSettingsGateView: View {
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @State private var unlocked = false
    @State private var showPrompt = false
    @State private var askedOnce = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !parental.isEnabledAndProtected || unlocked {
                NotesParentalControlView()
            } else {
                ZStack {
                    NotesAmbientWallpaper()
                    VStack(spacing: 16) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundColor(NotesPalette.accent)
                        Text("Contrôle parental verrouillé")
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                        Text("Entre le code parent pour ouvrir les réglages du contrôle parental.")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            showPrompt = true
                        } label: {
                            Text("Déverrouiller avec le code parent")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 13)
                                .background(NotesPalette.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(28)
                }
            }
        }
        .navigationTitle("Contrôle parental")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if parental.isEnabledAndProtected && !unlocked && !askedOnce {
                askedOnce = true
                showPrompt = true
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background { unlocked = false }
        }
        .sheet(isPresented: $showPrompt) {
            NotesParentalPINPromptSheet(
                title: "Contrôle parental",
                subtitle: "Entre le code parent pour ouvrir les réglages.",
                onSuccess: {
                    unlocked = true
                    showPrompt = false
                },
                onCancel: { showPrompt = false }
            )
        }
    }
}

// MARK: - Réglages du contrôle parental

struct NotesParentalControlView: View {
    @ObservedObject private var parental = NotesParentalControlManager.shared

    @State private var showSetupPIN = false
    @State private var enableAfterSetup = false
    @State private var showChangePINPrompt = false
    @State private var showChangePINSetup = false
    @State private var showPauseDialog = false
    @State private var showResetConfirm = false
    @State private var pendingActionPIN: PendingParentalAction? = nil
    @State private var errorText: String? = nil
    @State private var selectedTab: Int = 0

    private enum PendingParentalAction: Identifiable {
        case approveRequest
        case refuseRequest
        case resetAll
        var id: String {
            switch self {
            case .approveRequest: return "approve"
            case .refuseRequest: return "refuse"
            case .resetAll: return "reset"
            }
        }
    }

    private let quotaOptions = [0, 15, 20, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 480, 600, 720]

    var body: some View {
        List {
            Section {
                Picker("Contrôle parental", selection: $selectedTab) {
                    Text("Réglages").tag(0)
                    Text("Je suis parent").tag(1)
                    Text("Je suis enfant").tag(2)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }
            if selectedTab == 0 {
                statusSection
                pinSection
                quotaSection
                scheduleSection
                bedtimeSection
                appsSection
                protectionsSection
                pauseSection
                dangerSection
            } else if selectedTab == 1 {
                NotesParentalParentServerSections()
            } else {
                NotesParentalChildServerSections()
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Contrôle parental")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSetupPIN) {
            NotesParentalPINSetupSheet(
                title: "Code parent",
                onDone: {
                    showSetupPIN = false
                    if enableAfterSetup {
                        enableAfterSetup = false
                        parental.setEnabled(true)
                    }
                },
                onCancel: {
                    showSetupPIN = false
                    enableAfterSetup = false
                }
            )
        }
        .sheet(isPresented: $showChangePINPrompt) {
            NotesParentalPINPromptSheet(
                title: "Modifier le code parent",
                subtitle: "Entre d'abord le code parent actuel.",
                onSuccess: {
                    showChangePINPrompt = false
                    showChangePINSetup = true
                },
                onCancel: { showChangePINPrompt = false }
            )
        }
        .sheet(isPresented: $showChangePINSetup) {
            NotesParentalPINSetupSheet(
                title: "Nouveau code parent",
                subtitle: "Choisis un nouveau code de 4 à 8 chiffres.",
                onDone: { showChangePINSetup = false },
                onCancel: { showChangePINSetup = false }
            )
        }
        .sheet(item: $pendingActionPIN) { action in
            NotesParentalPINPromptSheet(
                title: pinTitle(for: action),
                subtitle: "Entre le code parent pour confirmer.",
                onSuccess: {
                    pendingActionPIN = nil
                    perform(action)
                },
                onCancel: { pendingActionPIN = nil }
            )
        }
        .confirmationDialog("Mettre en pause", isPresented: $showPauseDialog, titleVisibility: .visible) {
            Button("1 heure") { parental.pauseRules(hours: 1) }
            Button("4 heures") { parental.pauseRules(hours: 4) }
            Button("24 heures") { parental.pauseRules(hours: 24) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Pendant la pause, toutes les règles du contrôle parental sont suspendues (vacances, déplacement…). Le code parent reste nécessaire pour réactiver ou modifier les réglages.")
        }
        .alert("Tout effacer ?", isPresented: $showResetConfirm) {
            Button("Continuer", role: .destructive) { pendingActionPIN = .resetAll }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Toutes les règles, statistiques et l'historique du contrôle parental seront supprimés. Le code parent et les autres données de Note's ne sont pas touchés.")
        }
    }

    // MARK: Sections

    private var statusSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { parental.state.isEnabled },
                set: { value in toggleEnabled(value) }
            )) {
                NotesParentalRowLabel(icon: "person.2.fill", color: .green, title: "Activer le contrôle parental")
            }
            .tint(.green)

            HStack {
                NotesParentalRowLabel(icon: "clock.fill", color: .blue, title: "Temps utilisé aujourd'hui")
                Spacer()
                Text(NotesParentalControlManager.formatDuration(parental.todayUsedSeconds()))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
            }

            if let remaining = parental.todayRemainingMinutes() {
                let limit = parental.effectiveDailyQuota() + parental.bonusMinutesToday()
                let usedMinutes = parental.todayUsedSeconds() / 60
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Quota du jour")
                        Spacer()
                        Text("\(min(usedMinutes, limit)) / \(limit) min")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    ProgressView(value: min(1, Double(usedMinutes) / Double(max(1, limit))))
                        .tint(remaining <= 5 ? .red : NotesPalette.accent)
                }
            }

            if parental.bonusMinutesToday() > 0 {
                HStack {
                    NotesParentalRowLabel(icon: "plus.circle.fill", color: .mint, title: "Bonus accordé aujourd'hui")
                    Spacer()
                    Text("+\(parental.bonusMinutesToday()) min")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.green)
                }
            }

            if parental.temporaryUnlockRemaining > 0 {
                HStack {
                    NotesParentalRowLabel(icon: "lock.open.fill", color: .orange, title: "Déverrouillage temporaire")
                    Spacer()
                    Text("\(parental.temporaryUnlockRemaining / 60) min \(String(format: "%02d", parental.temporaryUnlockRemaining % 60)) s")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.orange)
                }
                Button(role: .destructive) {
                    parental.lockNow()
                } label: {
                    Label("Verrouiller maintenant", systemImage: "lock.fill")
                }
            }

            if let request = parental.state.pendingRequest {
                pendingRequestCard(request)
            }

            if parental.pauseRemaining > 0 {
                HStack {
                    NotesParentalRowLabel(icon: "pause.circle.fill", color: .indigo, title: "Règles en pause")
                    Spacer()
                    Text(NotesParentalControlManager.formatDuration(parental.pauseRemaining))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                Button {
                    parental.resumeRules()
                } label: {
                    Label("Reprendre les règles maintenant", systemImage: "play.circle.fill")
                }
            }
        } header: {
            Text("Contrôle parental")
        } footer: {
            Text("Le contrôle parental agit sur Note's et les apps lancées dans Note's. Les règles horaires s'appliquent à l'ouverture de Note's et pendant que Note's est ouvert. Sans serveur parent, rien n'est envoyé sur Internet ; avec « Je suis parent » ou « Je suis enfant », seules les règles et l'activité du contrôle parental passent par ton serveur parent.")
        }
    }

    private func pendingRequestCard(_ request: NotesParentalBonusRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.fill")
                    .foregroundColor(.orange)
                Text("Demande de temps supplémentaire")
                    .font(.system(size: 14, weight: .semibold))
            }
            Text("+\(request.requestedMinutes) min pour \(request.appName.isEmpty ? "Note's" : request.appName)\(request.reason.isEmpty ? "" : " — « \(request.reason) »")")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
            HStack(spacing: 10) {
                Button {
                    pendingActionPIN = .approveRequest
                } label: {
                    Text("Accorder +\(request.requestedMinutes) min")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.green, in: Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    pendingActionPIN = .refuseRequest
                } label: {
                    Text("Refuser")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var pinSection: some View {
        Section {
            if parental.hasParentPIN {
                Button {
                    showChangePINPrompt = true
                } label: {
                    HStack {
                        NotesParentalRowLabel(icon: "key.fill", color: .blue, title: "Modifier le code parent")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                }
                .foregroundColor(.primary)
            } else {
                Button {
                    enableAfterSetup = false
                    showSetupPIN = true
                } label: {
                    NotesParentalRowLabel(icon: "key.fill", color: .orange, title: "Configurer le code parent")
                }
                .foregroundColor(.primary)
            }
        } header: {
            Text("Code parent")
        } footer: {
            Text("Le code parent est distinct du code secret de Note's. Il protège les réglages du contrôle parental, les déverrouillages et les actions protégées. Après 5 erreurs, la saisie est bloquée quelque temps.")
        }
    }

    private var quotaSection: some View {
        Section {
            Picker(selection: Binding(
                get: { parental.state.dailyQuotaMinutes },
                set: { parental.setDailyQuota($0) }
            )) {
                ForEach(quotaOptions, id: \.self) { value in
                    Text(quotaLabel(value)).tag(value)
                }
            } label: {
                NotesParentalRowLabel(icon: "hourglass", color: .orange, title: "Quota quotidien")
            }

            Toggle(isOn: Binding(
                get: { parental.state.weekendQuotaEnabled },
                set: { parental.setWeekendQuotaEnabled($0) }
            )) {
                NotesParentalRowLabel(icon: "calendar", color: .purple, title: "Quota différent le week-end")
            }
            .tint(NotesPalette.accent)

            if parental.state.weekendQuotaEnabled {
                Picker(selection: Binding(
                    get: { parental.state.weekendQuotaMinutes },
                    set: { parental.setWeekendQuota($0) }
                )) {
                    ForEach(quotaOptions, id: \.self) { value in
                        Text(quotaLabel(value)).tag(value)
                    }
                } label: {
                    NotesParentalRowLabel(icon: "calendar.badge.clock", color: .purple, title: "Quota samedi et dimanche")
                }
            }

            Toggle(isOn: Binding(
                get: { parental.state.allowExtraTimeRequests },
                set: { parental.setAllowExtraTimeRequests($0) }
            )) {
                NotesParentalRowLabel(icon: "hand.raised.fill", color: .teal, title: "Autoriser la demande de temps")
            }
            .tint(NotesPalette.accent)
        } header: {
            Text("Temps d'écran")
        } footer: {
            Text("Le quota quotidien s'applique à l'ensemble des apps de Note's. Quand il est atteint, Note's se verrouille jusqu'au lendemain (sauf déverrouillage ou bonus accordé avec le code parent). Un quota à « Illimité » désactive cette limite.")
        }
    }

    private var scheduleSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { parental.state.scheduleEnabled },
                set: { parental.setScheduleEnabled($0) }
            )) {
                NotesParentalRowLabel(icon: "clock.badge.checkmark.fill", color: .blue, title: "Plages horaires autorisées")
            }
            .tint(NotesPalette.accent)

            if parental.state.scheduleEnabled {
                ForEach(NotesParentalControlManager.weekdayOrder, id: \.self) { weekday in
                    NavigationLink {
                        NotesParentalDayEditorView(weekday: weekday)
                    } label: {
                        HStack {
                            Text(NotesParentalControlManager.weekdayName(weekday))
                            Spacer()
                            Text(daySummary(weekday))
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2)
                        }
                    }
                }
            }
        } header: {
            Text("Plages autorisées")
        } footer: {
            Text("En dehors des plages cochées pour chaque jour, Note's est verrouillé. Un jour désactivé bloque toute la journée. Chaque plage peut être modifiée ou complétée (plusieurs plages par jour sont possibles).")
        }
    }

    private var bedtimeSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { parental.state.bedtimeEnabled },
                set: { parental.setBedtimeEnabled($0) }
            )) {
                NotesParentalRowLabel(icon: "moon.stars.fill", color: .indigo, title: "Heure du coucher")
            }
            .tint(.indigo)

            if parental.state.bedtimeEnabled {
                DatePicker(
                    selection: Binding(
                        get: { parental.date(fromMinute: parental.state.bedtimeStart) },
                        set: { newDate in
                            parental.setBedtime(start: parental.minutesOfDay(for: newDate), end: parental.state.bedtimeEnd)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                ) {
                    Text("Début")
                }
                DatePicker(
                    selection: Binding(
                        get: { parental.date(fromMinute: parental.state.bedtimeEnd) },
                        set: { newDate in
                            parental.setBedtime(start: parental.state.bedtimeStart, end: parental.minutesOfDay(for: newDate))
                        }
                    ),
                    displayedComponents: .hourAndMinute
                ) {
                    Text("Fin")
                }
            }
        } header: {
            Text("Heure du coucher")
        } footer: {
            Text("Note's se verrouille chaque soir entre le début et la fin choisis. Si la fin est plus tôt que le début, le coucher traverse minuit (par exemple 21:00 → 07:00).")
        }
    }

    private var appsSection: some View {
        Section {
            NavigationLink {
                NotesParentalAppsView()
            } label: {
                NotesParentalRowLabel(icon: "square.grid.2x2.fill", color: .orange, title: "Apps : blocage et limites")
            }
            NavigationLink {
                NotesParentalStatsView()
            } label: {
                NotesParentalRowLabel(icon: "chart.bar.fill", color: .blue, title: "Statistiques d'utilisation")
            }
            NavigationLink {
                NotesParentalHistoryView()
            } label: {
                NotesParentalRowLabel(icon: "list.bullet.rectangle.fill", color: .gray, title: "Historique")
            }
        } header: {
            Text("Apps & rapports")
        } footer: {
            Text("Pour chaque app : blocage total, limite quotidienne (minutes) et horaires autorisés propres à l'app. L'historique garde les refus de lancement, déverrouillages, bonus et modifications.")
        }
    }

    private var protectionsSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { parental.state.requirePINToInstall },
                set: { parental.setRequirePIN($0, for: .install) }
            )) {
                NotesParentalRowLabel(icon: "plus.app.fill", color: .green, title: "Code parent pour installer une app")
            }
            .tint(NotesPalette.accent)

            Toggle(isOn: Binding(
                get: { parental.state.requirePINToDelete },
                set: { parental.setRequirePIN($0, for: .delete) }
            )) {
                NotesParentalRowLabel(icon: "trash.fill", color: .red, title: "Code parent pour supprimer")
            }
            .tint(NotesPalette.accent)

            Toggle(isOn: Binding(
                get: { parental.state.requirePINToChangeSettings },
                set: { parental.setRequirePIN($0, for: .changeSettings) }
            )) {
                NotesParentalRowLabel(icon: "gearshape.fill", color: .gray, title: "Code parent pour les réglages")
            }
            .tint(NotesPalette.accent)

            Toggle(isOn: Binding(
                get: { parental.state.requirePINToImportData },
                set: { parental.setRequirePIN($0, for: .importData) }
            )) {
                NotesParentalRowLabel(icon: "square.and.arrow.down.fill", color: .blue, title: "Code parent pour importer des données")
            }
            .tint(NotesPalette.accent)
        } header: {
            Text("Protections")
        } footer: {
            Text("Ces protections demandent le code parent : installer une app, supprimer une app ou ses données, ouvrir le stockage et les réglages avancés, importer une sauvegarde. Le contrôle parental lui-même demande toujours le code parent pour être ouvert ou modifié.")
        }
    }

    private var pauseSection: some View {
        Section {
            Button {
                showPauseDialog = true
            } label: {
                NotesParentalRowLabel(icon: "pause.circle.fill", color: .indigo, title: "Mettre en pause (vacances…)")
            }
            .foregroundColor(.primary)
            .disabled(!parental.state.isEnabled || parental.pauseRemaining > 0)
        } footer: {
            Text("La pause suspend temporairement toutes les règles sans modifier tes réglages. Elle se termine toute seule et peut être arrêtée à tout moment.")
        }
    }

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) {
                showResetConfirm = true
            } label: {
                NotesParentalRowLabel(icon: "arrow.counterclockwise.circle.fill", color: .red, title: "Tout effacer (règles, stats, historique)")
            }
        }
    }

    // MARK: Aides

    private func toggleEnabled(_ value: Bool) {
        if value {
            guard parental.hasParentPIN else {
                enableAfterSetup = true
                showSetupPIN = true
                return
            }
            parental.setEnabled(true)
        } else {
            parental.setEnabled(false)
        }
    }

    private func quotaLabel(_ value: Int) -> String {
        value == 0 ? "Illimité" : NotesParentalControlManager.formatMinutes(value)
    }

    private func daySummary(_ weekday: Int) -> String {
        let rule = parental.dayRule(weekday: weekday)
        if !rule.allowed { return "Bloqué" }
        if rule.windows.isEmpty { return "Aucune plage" }
        return rule.windows
            .sorted { $0.startMinute < $1.startMinute }
            .map { "\(NotesParentalControlManager.formatClock($0.startMinute))–\(NotesParentalControlManager.formatClock($0.endMinute))" }
            .joined(separator: ", ")
    }

    private func pinTitle(for action: PendingParentalAction) -> String {
        switch action {
        case .approveRequest: return "Accepter la demande"
        case .refuseRequest: return "Refuser la demande"
        case .resetAll: return "Tout effacer"
        }
    }

    private func perform(_ action: PendingParentalAction) {
        switch action {
        case .approveRequest:
            parental.approvePendingRequest()
        case .refuseRequest:
            parental.refusePendingRequest()
        case .resetAll:
            parental.resetAll()
        }
    }
}

// MARK: - Éditeur d'un jour (plages horaires)

struct NotesParentalDayEditorView: View {
    let weekday: Int
    @ObservedObject private var parental = NotesParentalControlManager.shared

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { parental.dayRule(weekday: weekday).allowed },
                    set: { value in
                        parental.updateDayRule(weekday) { $0.allowed = value }
                    }
                )) {
                    NotesParentalRowLabel(icon: "calendar", color: .blue, title: "Jour autorisé")
                }
                .tint(NotesPalette.accent)
            } footer: {
                Text("Si le jour n'est pas autorisé, Note's reste verrouillé toute la journée.")
            }

            if parental.dayRule(weekday: weekday).allowed {
                Section {
                    let windows = parental.dayRule(weekday: weekday).windows
                    if windows.isEmpty {
                        Text("Aucune plage : ajoute-en une pour autoriser du temps ce jour-là.")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    ForEach(windows) { window in
                        VStack(spacing: 8) {
                            DatePicker(
                                selection: bindingForWindow(window.id, isStart: true),
                                displayedComponents: .hourAndMinute
                            ) {
                                Text("De")
                            }
                            DatePicker(
                                selection: bindingForWindow(window.id, isStart: false),
                                displayedComponents: .hourAndMinute
                            ) {
                                Text("À")
                            }
                            if window.endMinute < window.startMinute {
                                Text("Cette plage traverse minuit.")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Button(role: .destructive) {
                                parental.updateDayRule(weekday) { rule in
                                    rule.windows.removeAll { $0.id == window.id }
                                }
                            } label: {
                                Label("Supprimer cette plage", systemImage: "trash")
                                    .font(.system(size: 13))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        parental.updateDayRule(weekday) { rule in
                            let ids = offsets.map { rule.windows[$0].id }
                            rule.windows.removeAll { ids.contains($0.id) }
                        }
                    }
                    Button {
                        parental.updateDayRule(weekday) { rule in
                            rule.windows.append(NotesParentalTimeWindow(startMinute: 14 * 60, endMinute: 18 * 60))
                        }
                    } label: {
                        Label("Ajouter une plage", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Plages autorisées")
                } footer: {
                    Text("Glisse vers la gauche sur une plage pour la supprimer. Si elle est déjà autorisée par une autre plage, elle reste autorisée.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle(NotesParentalControlManager.weekdayName(weekday))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bindingForWindow(_ id: UUID, isStart: Bool) -> Binding<Date> {
        Binding(
            get: {
                let rule = parental.dayRule(weekday: weekday)
                let minute = rule.windows.first(where: { $0.id == id }).map { isStart ? $0.startMinute : $0.endMinute } ?? (isStart ? 8 * 60 : 20 * 60)
                return parental.date(fromMinute: minute)
            },
            set: { newDate in
                let minute = parental.minutesOfDay(for: newDate)
                parental.updateDayRule(weekday) { rule in
                    guard let index = rule.windows.firstIndex(where: { $0.id == id }) else { return }
                    if isStart {
                        rule.windows[index].startMinute = minute
                    } else {
                        rule.windows[index].endMinute = minute
                    }
                }
            }
        )
    }
}

// MARK: - Liste des apps (blocage / limites)

struct NotesParentalAppsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @State private var query = ""

    private var allApps: [LCAppModel] {
        var list = sharedModel.apps + sharedModel.hiddenApps
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.displayName.localizedCaseInsensitiveContains(q)
                    || $0.bundleIdentifier.localizedCaseInsensitiveContains(q)
            }
        }
        return list.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        List {
            if allApps.isEmpty {
                Text(query.isEmpty ? "Aucune app installée dans Note's pour le moment." : "Aucune app ne correspond à « \(query) ».")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            } else {
                Section {
                    ForEach(allApps, id: \.self) { app in
                        NavigationLink {
                            NotesParentalAppRuleView(bundleID: app.bundleIdentifier, name: app.displayName)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "app.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 32, height: 32)
                                    .background(statusColor(app), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                    Text(statusText(app))
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Chaque app peut être bloquée, limitée en minutes par jour, ou autorisée seulement sur ses propres plages horaires. Une app sans règle suit uniquement les règles générales (plages, coucher, quota).")
                }
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Rechercher une app")
        .navigationTitle("Apps")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusText(_ app: LCAppModel) -> String {
        let rule = parental.appRule(for: app.bundleIdentifier)
        var parts: [String] = []
        if rule.blocked { parts.append("Bloquée") }
        if rule.dailyLimitMinutes > 0 { parts.append("Limite \(NotesParentalControlManager.formatMinutes(rule.dailyLimitMinutes))/jour") }
        if rule.customScheduleEnabled { parts.append("Horaires propres") }
        if parts.isEmpty { parts.append("Autorisée") }
        return parts.joined(separator: " · ")
    }

    private func statusColor(_ app: LCAppModel) -> Color {
        let rule = parental.appRule(for: app.bundleIdentifier)
        if rule.blocked { return .red }
        if rule.dailyLimitMinutes > 0 || rule.customScheduleEnabled { return .orange }
        return .green
    }
}

// MARK: - Règle d'une app

struct NotesParentalAppRuleView: View {
    let bundleID: String
    let name: String
    @ObservedObject private var parental = NotesParentalControlManager.shared

    private let limitOptions = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 300, 360, 480]

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { parental.appRule(for: bundleID).blocked },
                    set: { value in
                        parental.updateAppRule(bundleID) { $0.blocked = value }
                    }
                )) {
                    NotesParentalRowLabel(icon: "hand.raised.fill", color: .red, title: "Bloquer cette app")
                }
                .tint(.red)
            } footer: {
                Text("Une app bloquée ne s'ouvre jamais, même avec du temps restant. Un parent peut la débloquer avec le code parent sur l'écran de l'app.")
            }

            Section {
                Picker(selection: Binding(
                    get: { parental.appRule(for: bundleID).dailyLimitMinutes },
                    set: { value in
                        parental.updateAppRule(bundleID) { $0.dailyLimitMinutes = value }
                    }
                )) {
                    ForEach(limitOptions, id: \.self) { value in
                        Text(value == 0 ? "Illimité" : NotesParentalControlManager.formatMinutes(value)).tag(value)
                    }
                } label: {
                    NotesParentalRowLabel(icon: "hourglass", color: .orange, title: "Limite quotidienne")
                }

                HStack {
                    NotesParentalRowLabel(icon: "clock.fill", color: .blue, title: "Utilisé aujourd'hui")
                    Spacer()
                    let used = parental.appSeconds(bundleID)
                    Text("\(NotesParentalControlManager.formatDuration(used)) / \(limitLabel)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }

                Button {
                    parental.resetTodayUsage(bundleID: bundleID)
                } label: {
                    Label("Remettre le temps du jour à zéro", systemImage: "arrow.counterclockwise")
                }
                .disabled(parental.appSeconds(bundleID) == 0)
            } header: {
                Text("Limite de temps")
            } footer: {
                Text("La limite se compte par jour (remise à zéro à minuit). Le bonus accordé par un parent aujourd'hui s'ajoute à cette limite.")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { parental.appRule(for: bundleID).customScheduleEnabled },
                    set: { value in
                        parental.updateAppRule(bundleID) { $0.customScheduleEnabled = value }
                    }
                )) {
                    NotesParentalRowLabel(icon: "clock.badge.checkmark.fill", color: .blue, title: "Horaires propres à l'app")
                }
                .tint(NotesPalette.accent)

                if parental.appRule(for: bundleID).customScheduleEnabled {
                    let windows = parental.appRule(for: bundleID).allowedWindows
                    if windows.isEmpty {
                        Text("Aucune plage : l'app est bloquée toute la journée.")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    ForEach(windows) { window in
                        VStack(spacing: 8) {
                            DatePicker(selection: bindingForWindow(window.id, isStart: true), displayedComponents: .hourAndMinute) {
                                Text("De")
                            }
                            DatePicker(selection: bindingForWindow(window.id, isStart: false), displayedComponents: .hourAndMinute) {
                                Text("À")
                            }
                            Button(role: .destructive) {
                                parental.updateAppRule(bundleID) { rule in
                                    rule.allowedWindows.removeAll { $0.id == window.id }
                                }
                            } label: {
                                Label("Supprimer cette plage", systemImage: "trash")
                                    .font(.system(size: 13))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    Button {
                        parental.updateAppRule(bundleID) { rule in
                            rule.allowedWindows.append(NotesParentalTimeWindow(startMinute: 14 * 60, endMinute: 18 * 60))
                        }
                    } label: {
                        Label("Ajouter une plage", systemImage: "plus.circle.fill")
                    }
                }
            } header: {
                Text("Horaires autorisés pour cette app")
            } footer: {
                Text("Quand cette option est active, l'app ne s'ouvre que pendant ses plages (chaque jour de la semaine). Les règles générales (coucher, quota, plages générales) s'appliquent aussi.")
            }

            Section {
                Button(role: .destructive) {
                    parental.resetAppRule(bundleID)
                } label: {
                    Label("Effacer la règle de cette app", systemImage: "arrow.counterclockwise.circle.fill")
                }
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            parental.registerAppName(name, for: bundleID)
        }
    }

    private var limitLabel: String {
        let rule = parental.appRule(for: bundleID)
        if rule.dailyLimitMinutes <= 0 { return "illimité" }
        return NotesParentalControlManager.formatMinutes(rule.dailyLimitMinutes)
    }

    private func bindingForWindow(_ id: UUID, isStart: Bool) -> Binding<Date> {
        Binding(
            get: {
                let rule = parental.appRule(for: bundleID)
                let minute = rule.allowedWindows.first(where: { $0.id == id }).map { isStart ? $0.startMinute : $0.endMinute } ?? (isStart ? 8 * 60 : 20 * 60)
                return parental.date(fromMinute: minute)
            },
            set: { newDate in
                let minute = parental.minutesOfDay(for: newDate)
                parental.updateAppRule(bundleID) { rule in
                    guard let index = rule.allowedWindows.firstIndex(where: { $0.id == id }) else { return }
                    if isStart {
                        rule.allowedWindows[index].startMinute = minute
                    } else {
                        rule.allowedWindows[index].endMinute = minute
                    }
                }
            }
        )
    }
}

// MARK: - Statistiques

struct NotesParentalStatsView: View {
    @ObservedObject private var parental = NotesParentalControlManager.shared

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEE"
        return f
    }()

    private static let dayNumberFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d"
        return f
    }()

    var body: some View {
        List {
            todaySection
            weekSection
            appsSection
            summarySection
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Statistiques")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var todaySection: some View {
        Section {
            HStack {
                NotesParentalRowLabel(icon: "clock.fill", color: .blue, title: "Aujourd'hui")
                Spacer()
                Text(NotesParentalControlManager.formatDuration(parental.todayUsedSeconds()))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }
            let quota = parental.effectiveDailyQuota()
            if quota > 0 {
                let total = quota + parental.bonusMinutesToday()
                let usedMinutes = parental.todayUsedSeconds() / 60
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Quota du jour")
                        Spacer()
                        Text("\(min(usedMinutes, total)) / \(total) min")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    ProgressView(value: min(1, Double(usedMinutes) / Double(max(1, total))))
                        .tint(usedMinutes >= total ? .red : NotesPalette.accent)
                }
            } else {
                Text("Aucun quota quotidien défini.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("Aujourd'hui")
        }
    }

    private var weekSection: some View {
        Section {
            let totals = parental.dailyTotals(days: 7)
            let maxSeconds = max(1, totals.map { $0.seconds }.max() ?? 1)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(totals.indices, id: \.self) { index in
                    let item = totals[index]
                    VStack(spacing: 4) {
                        Text(item.seconds > 0 ? NotesParentalControlManager.formatDuration(item.seconds) : "")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(NotesPalette.accentGradient)
                            .frame(height: max(4, CGFloat(item.seconds) / CGFloat(maxSeconds) * 110))
                        Text(Self.dayFormatter.string(from: item.day))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text(Self.dayNumberFormatter.string(from: item.day))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
        } header: {
            Text("7 derniers jours")
        }
    }

    private var appsSection: some View {
        Section {
            let usage = parental.appUsageToday()
            if usage.isEmpty {
                Text("Aucune utilisation enregistrée aujourd'hui.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(usage.enumerated()), id: \.offset) { entry in
                    appUsageRow(bundleID: entry.element.bundleID, seconds: entry.element.seconds)
                }
            }
        } header: {
            Text("Apps aujourd'hui")
        } footer: {
            Text("Le temps est compté à partir du lancement d'une app jusqu'au retour dans Note's. Il peut donc inclure quelques secondes passées hors de l'app.")
        }
    }

    private func appUsageRow(bundleID: String, seconds: Int) -> some View {
        let name = parental.appDisplayName(for: bundleID)
        let rule = parental.appRule(for: bundleID)
        let usedMinutes = seconds / 60
        let limit = rule.dailyLimitMinutes > 0 ? rule.dailyLimitMinutes + parental.bonusMinutesToday() : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(name)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(limit > 0
                     ? "\(NotesParentalControlManager.formatDuration(seconds)) / \(NotesParentalControlManager.formatMinutes(limit))"
                     : NotesParentalControlManager.formatDuration(seconds))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            if limit > 0 {
                ProgressView(value: min(1, Double(usedMinutes) / Double(max(1, limit))))
                    .tint(usedMinutes >= limit ? .red : NotesPalette.accent)
            }
        }
        .padding(.vertical, 2)
    }

    private var summarySection: some View {
        Section {
            HStack {
                NotesParentalRowLabel(icon: "calendar", color: .purple, title: "Total sur 7 jours")
                Spacer()
                Text(NotesParentalControlManager.formatDuration(parental.weekTotalSeconds()))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            HStack {
                NotesParentalRowLabel(icon: "hand.raised.fill", color: .red, title: "Lancements bloqués (7 jours)")
                Spacer()
                Text("\(parental.blockedCount(days: 7))")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("Résumé")
        }
    }
}

// MARK: - Historique

struct NotesParentalHistoryView: View {
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @State private var confirmClear = false

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        List {
            if parental.state.events.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 30))
                            .foregroundColor(.green)
                        Text("Aucun événement enregistré.")
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            } else {
                Section {
                    ForEach(parental.state.events) { event in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: parental.eventKindIcon(event.kind))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 28, height: 28)
                                .background(color(for: event.kind), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title)
                                    .font(.system(size: 14, weight: .semibold))
                                if !event.appName.isEmpty {
                                    Text(event.appName)
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            Text(Self.formatter.string(from: event.date))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                } footer: {
                    Text("Les 400 derniers événements sont conservés (blocages, déverrouillages, bonus, demandes, modifications).")
                }

                Section {
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("Effacer l'historique", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Historique")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Effacer l'historique ?", isPresented: $confirmClear) {
            Button("Effacer", role: .destructive) { parental.clearHistory() }
            Button("Annuler", role: .cancel) {}
        }
    }

    private func color(for kind: String) -> Color {
        switch kind {
        case "blocked": return .red
        case "unlocked": return .orange
        case "bonus": return .green
        case "request": return .teal
        case "pin": return .blue
        case "delete": return .pink
        case "install": return .green
        default: return .gray
        }
    }
}

// MARK: - Écran de verrouillage (contrôle parental actif)

struct NotesParentalLockScreen: View {
    let lock: NotesParentalGlobalLock
    @ObservedObject private var parental = NotesParentalControlManager.shared

    @State private var showPIN = false
    @State private var showRequest = false
    @State private var showApprovePIN = false
    @State private var showRefusePIN = false
    @State private var justSentRequest = false

    var body: some View {
        ZStack {
            NotesAmbientWallpaper()
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: symbolName)
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 104, height: 104)
                        .background(NotesPalette.accentGradient, in: Circle())
                        .shadow(color: NotesPalette.accent.opacity(0.35), radius: 16, x: 0, y: 8)
                        .padding(.top, 40)

                    Text(lock.title)
                        .font(.system(size: 27, weight: .heavy, design: .rounded))
                        .multilineTextAlignment(.center)

                    Text(lock.message)
                        .font(.system(size: 15))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)

                    usageCard

                    if let request = parental.state.pendingRequest {
                        pendingCard(request)
                    } else if justSentRequest {
                        Text("Demande envoyée. Un parent doit maintenant entrer son code pour l'accepter.")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.green)
                            .multilineTextAlignment(.center)
                        Button {
                            showApprovePIN = true
                        } label: {
                            Text("Un parent : accepter la demande")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.green, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else if parental.state.allowExtraTimeRequests {
                        Button {
                            showRequest = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle.fill")
                                Text("Demander plus de temps")
                            }
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundColor(NotesPalette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        showPIN = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.open.fill")
                            Text("Déverrouillage parent")
                        }
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(NotesPalette.accentGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Text("Le contrôle parental s'applique aux apps lancées dans Note's. Le déverrouillage parent ouvre Note's pendant 15 minutes.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 30)
                }
                .padding(.horizontal, 26)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showPIN) {
            NotesParentalPINPromptSheet(
                title: "Déverrouillage parent",
                subtitle: "Entre le code parent pour ouvrir Note's pendant 15 minutes.",
                onSuccess: {
                    showPIN = false
                    parental.setTemporaryUnlock(minutes: 15)
                },
                onCancel: { showPIN = false }
            )
        }
        .sheet(isPresented: $showRequest) {
            NotesParentalRequestSheet(
                appName: "Note's",
                onSent: {
                    showRequest = false
                    justSentRequest = true
                },
                onCancel: { showRequest = false }
            )
        }
        .sheet(isPresented: $showApprovePIN) {
            NotesParentalPINPromptSheet(
                title: "Accepter la demande",
                subtitle: "Entre le code parent pour accorder le temps demandé.",
                onSuccess: {
                    showApprovePIN = false
                    justSentRequest = false
                    parental.approvePendingRequest()
                },
                onCancel: { showApprovePIN = false }
            )
        }
        .sheet(isPresented: $showRefusePIN) {
            NotesParentalPINPromptSheet(
                title: "Refuser la demande",
                subtitle: "Entre le code parent pour refuser la demande.",
                onSuccess: {
                    showRefusePIN = false
                    justSentRequest = false
                    parental.refusePendingRequest()
                },
                onCancel: { showRefusePIN = false }
            )
        }
        .onChange(of: parental.state.pendingRequest?.id) { newValue in
            if newValue != nil { justSentRequest = false }
        }
    }

    private var usageCard: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Aujourd'hui")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(NotesParentalControlManager.formatDuration(parental.todayUsedSeconds()))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }
            let quota = parental.effectiveDailyQuota()
            if quota > 0 {
                let total = quota + parental.bonusMinutesToday()
                let usedMinutes = parental.todayUsedSeconds() / 60
                ProgressView(value: min(1, Double(usedMinutes) / Double(max(1, total))))
                    .tint(usedMinutes >= total ? .red : NotesPalette.accent)
                HStack {
                    Text("Quota : \(total) min")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                    if quota <= 0 {
                        EmptyView()
                    }
                }
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func pendingCard(_ request: NotesParentalBonusRequest) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.fill")
                    .foregroundColor(.orange)
                Text("Demande envoyée : +\(request.requestedMinutes) min")
                    .font(.system(size: 14, weight: .semibold))
            }
            Text("Un parent doit entrer le code parent pour accepter ou refuser.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button {
                    showApprovePIN = true
                } label: {
                    Text("Accepter")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                Button {
                    showRefusePIN = true
                } label: {
                    Text("Refuser")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Button {
                parental.refusePendingRequest()
            } label: {
                Text("Annuler ma demande")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var symbolName: String {
        switch lock.kind {
        case "bedtime": return "moon.stars.fill"
        case "quota": return "hourglass"
        default: return "clock.fill"
        }
    }
}

// MARK: - App bloquée au lancement

struct NotesParentalBlockedSheet: View {
    let appName: String
    let bundleID: String
    let decision: NotesParentalDecision
    let onUnlocked: () -> Void
    let onClose: () -> Void

    @ObservedObject private var parental = NotesParentalControlManager.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var showPIN = false
    @State private var showRequest = false
    @State private var requestSent = false

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()
                ScrollView {
                    VStack(spacing: 18) {
                        Image(systemName: decision.isAppBlocked ? "hand.raised.fill" : "hourglass")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 84, height: 84)
                            .background(Color.orange, in: Circle())
                            .padding(.top, 12)

                        Text(decision.title)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.center)

                        Text(decision.message)
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)

                        usageLine

                        if requestSent || parental.state.pendingRequest != nil {
                            requestStatusCard
                        } else if decision.canRequestExtra || parental.state.allowExtraTimeRequests {
                            Button {
                                showRequest = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "plus.circle.fill")
                                    Text("Demander plus de temps")
                                }
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundColor(NotesPalette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            showPIN = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "lock.open.fill")
                                Text("Déverrouillage parent (15 min)")
                            }
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(NotesPalette.accentGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Text("Le code parent est demandé pour accorder du temps ou ouvrir l'app. Sans code, l'app reste fermée.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 24)
                    }
                    .padding(.horizontal, 26)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(appName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Fermer") { close() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(isPresented: $showPIN) {
            NotesParentalPINPromptSheet(
                title: "Déverrouillage parent",
                subtitle: "Entre le code parent pour ouvrir \(appName) pendant 15 minutes.",
                onSuccess: {
                    showPIN = false
                    parental.setTemporaryUnlock(minutes: 15)
                    parental.log(kind: "unlocked", title: "App débloquée par un parent (15 min)", appName: appName)
                    parental.save()
                    presentationMode.wrappedValue.dismiss()
                    onUnlocked()
                },
                onCancel: { showPIN = false }
            )
        }
        .sheet(isPresented: $showRequest) {
            NotesParentalRequestSheet(
                appName: appName,
                onSent: {
                    showRequest = false
                    requestSent = true
                },
                onCancel: { showRequest = false }
            )
        }
    }

    private var usageLine: some View {
        let used = parental.appSeconds(bundleID)
        let rule = parental.appRule(for: bundleID)
        var text = "Temps utilisé aujourd'hui : \(NotesParentalControlManager.formatDuration(used))"
        if rule.dailyLimitMinutes > 0 {
            text += " / \(NotesParentalControlManager.formatMinutes(rule.dailyLimitMinutes + parental.bonusMinutesToday()))"
        }
        return Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
    }

    private var requestStatusCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.fill")
                    .foregroundColor(.orange)
                Text("Demande envoyée")
                    .font(.system(size: 14, weight: .semibold))
            }
            if let request = parental.state.pendingRequest {
                Text("+\(request.requestedMinutes) min pour \(appName). Un parent peut l'accepter dans Réglages › Contrôle parental, ou ici avec le code parent.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Un parent peut l'accepter dans Réglages › Contrôle parental, ou ici avec le code parent.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func close() {
        presentationMode.wrappedValue.dismiss()
        onClose()
    }
}

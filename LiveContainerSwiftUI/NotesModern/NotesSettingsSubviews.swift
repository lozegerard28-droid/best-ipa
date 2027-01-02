//
//  NotesSettingsSubviews.swift
//  Note's
//
//  Sous-menus de l'onglet Réglages, façon app Réglages d'iOS, avec le fond
//  Liquid Glass partout (papier peint ambiant + listes transparentes) :
//  Apparence & interface, Sécurité & contrôle parental, Apps & exécution,
//  Débogage & Android, Comportement, Stockage et Sauvegarde, serveur & stockage.
//

import Combine
import Foundation
import Security
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

// MARK: - Ligne de menu réutilisable

struct NotesSettingsIconLabel: View {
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

struct NotesSettingsMenuLabel: View {
    let icon: String
    let color: Color
    let title: String
    var value: String? = nil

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
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }
}

/// Tâche protégée par le code parent : demande le code avant d'exécuter l'action.
@MainActor
func notesRequireParentalAuthorization(for action: NotesParentalProtectedAction) async -> Bool {
    let manager = NotesParentalControlManager.shared
    guard manager.requiresPIN(for: action) else { return true }
    return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        let request = NotesParentalAuthRequest(action: action, continuation: continuation)
        manager.enqueueAuthorization(request)
    }
}

// MARK: - Fond Liquid Glass des pages Réglages

extension View {
    /// Papier peint ambiant + liste transparente : même look « Liquid Glass »
    /// que la page d'accueil des Réglages, sur tous les sous-menus.
    func notesGlassSettingsPage() -> some View {
        self
            .notesHideScrollBackground()
            .background(NotesAmbientWallpaper().ignoresSafeArea())
    }
}

// MARK: - Apparence & interface

struct NotesAppearanceSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var security = NotesSecurityManager.shared
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false
    @AppStorage("LCFrameShortcutIcons") private var frameShortIcon = false
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) private var strictHiding = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    ForEach(NotesAppearanceMode.allCases) { mode in
                        appearanceOptionCard(mode)
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("Thème")
            } footer: {
                Text("Basculez instantanément entre le mode Automatique iOS, Clair ou Sombre sur l'ensemble de Note's et sa barre Liquid Glass.")
            }

            Section {
                Picker(selection: $security.wallpaperTheme) {
                    ForEach(NotesWallpaperTheme.allCases) { theme in
                        Text(theme.title.loc).tag(theme)
                    }
                } label: {
                    NotesSettingsIconLabel(icon: "sparkles", color: .pink, title: "Fond d'écran Apps")
                }
            } header: {
                Text("Fond d'écran")
            } footer: {
                Text("Choisis le dégradé affiché derrière l'écran d'accueil. Pour une photo personnelle, utilise « Personnaliser l'écran d'accueil » ci-dessous.")
            }

            Section {
                if #available(iOS 18.0, *) {
                    Toggle(isOn: $darkModeIcon) {
                        NotesSettingsIconLabel(icon: "moon.stars.fill", color: .indigo, title: "Icônes d'apps en mode sombre")
                    }
                    .tint(NotesPalette.accent)
                }
                Toggle(isOn: $frameShortIcon) {
                    NotesSettingsIconLabel(icon: "app.badge", color: .orange, title: "Encadrer les raccourcis WebClip")
                }
                .tint(NotesPalette.accent)
            } header: {
                Text("Icônes")
            } footer: {
                Text("Le mode sombre des icônes suit iOS 18 et plus. Les raccourcis WebClip encadrés sont plus faciles à repérer sur l'écran d'accueil.")
            }

            Section {
                NavigationLink {
                    NotesHomeCustomizationView()
                } label: {
                    NotesSettingsIconLabel(icon: "square.grid.3x3.square", color: .orange, title: "Personnaliser l'écran d'accueil")
                }

                if sharedModel.isHiddenAppUnlocked {
                    Toggle(isOn: $strictHiding) {
                        NotesSettingsIconLabel(icon: "eye.trianglebadge.exclamationmark.fill", color: .red, title: "Masquage strict des apps cachées")
                    }
                    .tint(NotesPalette.accent)
                }
            } header: {
                Text("Écran d'accueil")
            } footer: {
                Text("Fond d'écran clair et sombre, taille des icônes, Dock, étiquettes, retour haptique et masquage strict des apps cachées.")
            }

            NotesAppIconPickerSection()

            Section {
                NavigationLink {
                    NotesLanguageListView()
                } label: {
                    NotesSettingsMenuLabel(
                        icon: "globe",
                        color: .blue,
                        title: "Langue de l'interface",
                        value: NotesLanguageManager.currentDisplayName
                    )
                }
            } header: {
                Text("Langue")
            } footer: {
                Text("Toutes les traductions sont intégrées à l'app : aucune connexion n'est nécessaire. La nouvelle langue s'applique au prochain lancement.")
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Apparence & interface")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func appearanceOptionCard(_ mode: NotesAppearanceMode) -> some View {
        let isSelected = security.appearanceMode == mode
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                security.appearanceMode = mode
            }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    switch mode {
                    case .light:
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color(red: 0.96, green: 0.95, blue: 0.93))
                        miniScreenMockup(isDark: false)
                    case .dark:
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color(red: 0.08, green: 0.09, blue: 0.13))
                        miniScreenMockup(isDark: true)
                    case .auto:
                        HStack(spacing: 0) {
                            Color(red: 0.96, green: 0.95, blue: 0.93)
                            Color(red: 0.08, green: 0.09, blue: 0.13)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        miniScreenMockup(isDark: false)
                            .opacity(0.88)
                    }
                }
                .frame(height: 62)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color(red: 0.98, green: 0.56, blue: 0.06) : Color.primary.opacity(0.10),
                            lineWidth: isSelected ? 2.2 : 0.8
                        )
                )

                HStack(spacing: 4) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : mode.iconName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isSelected ? Color(red: 0.98, green: 0.56, blue: 0.06) : .secondary)
                    Text(mode.title.loc)
                        .font(.system(size: 12.5, weight: isSelected ? .bold : .medium, design: .rounded))
                        .foregroundColor(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func miniScreenMockup(isDark: Bool) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(idx == 0
                              ? Color(red: 0.98, green: 0.56, blue: 0.06)
                              : (isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)))
                        .frame(width: 11, height: 11)
                }
            }
            Spacer().frame(height: 6)
            Capsule()
                .fill(isDark ? Color.white.opacity(0.20) : Color.white.opacity(0.85))
                .frame(width: 48, height: 9)
        }
    }
}

// MARK: - Écran d'accueil

struct NotesHomeScreenSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) private var strictHiding = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    NotesHomeCustomizationView()
                } label: {
                    NotesSettingsMenuLabel(icon: "square.grid.3x3.square", color: .orange, title: "Personnaliser l'écran d'accueil")
                }
            } footer: {
                Text("Fond d'écran clair et sombre, taille des icônes (Standard ou Grandes), Dock, étiquettes et retour haptique.")
            }

            if sharedModel.isHiddenAppUnlocked {
                Section {
                    Toggle(isOn: $strictHiding) {
                        NotesSettingsIconLabel(icon: "eye.trianglebadge.exclamationmark.fill", color: .red, title: "Masquage strict des apps cachées")
                    }
                    .tint(NotesPalette.accent)
                } footer: {
                    Text("Les apps cachées ne sont plus ouvertes par les liens tant que le mode caché n'est pas déverrouillé.")
                }
            }

            NotesAppIconPickerSection()
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Écran d'accueil")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sécurité & contrôle parental

struct NotesSecuritySettingsView: View {
    @ObservedObject private var security = NotesSecurityManager.shared
    @ObservedObject private var localNotesStore = LocalNotesStore.shared
    @ObservedObject private var parental = NotesParentalControlManager.shared

    @State private var showChangePasscodeModal = false
    @State private var showEnablePasscodeModal = false
    @State private var showDisablePasscodeModal = false
    @State private var successShow = false
    @State private var successInfo = ""

    private var parentalValue: String {
        guard parental.isEnabledAndProtected else { return "Désactivé" }
        if parental.temporaryUnlockRemaining > 0 { return "Déverrouillé" }
        if parental.pauseRemaining > 0 { return "En pause" }
        if parental.state.pendingRequest != nil { return "Demande en attente" }
        return "Actif"
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    NotesParentalSettingsGateView()
                } label: {
                    NotesSettingsMenuLabel(
                        icon: "person.2.fill",
                        color: .green,
                        title: "Contrôle parental",
                        value: parentalValue
                    )
                }
            } header: {
                Text("Contrôle parental")
            } footer: {
                Text("Apps bloquées, limite de temps par app et par jour, plages horaires, heure du coucher, quota quotidien, pauses et demandes de temps supplémentaire. Sans serveur parent, tout reste sur cet iPhone ; les onglets « Je suis parent » et « Je suis enfant » permettent de synchroniser les règles et demandes avec le téléphone parent.")
            }

            Section {
                if security.isPasscodeEnabled {
                    Button {
                        security.lockNow(openDecoyDirectly: true)
                    } label: {
                        NotesSettingsIconLabel(icon: "note.text", color: Color(red: 0.96, green: 0.60, blue: 0.08), title: "Basculer vers le leurre Notes")
                    }
                    .foregroundColor(.primary)

                    Button {
                        security.lockNow(openDecoyDirectly: false)
                    } label: {
                        NotesSettingsIconLabel(icon: "lock.fill", color: .orange, title: "Verrouiller sur le clavier secret")
                    }
                    .foregroundColor(.primary)

                    Button {
                        showChangePasscodeModal = true
                    } label: {
                        HStack {
                            NotesSettingsIconLabel(icon: "key.fill", color: .blue, title: "Modifier le code secret")
                            Spacer()
                            Text("\(security.passcodeLength) chiffres")
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                        }
                    }
                    .foregroundColor(.primary)

                    if security.canUseBiometrics() {
                        Toggle(isOn: $security.biometricsEnabled) {
                            NotesSettingsIconLabel(
                                icon: security.biometricTypeString == "Touch ID" ? "touchid" : "faceid",
                                color: .green,
                                title: "Déverrouiller avec \(security.biometricTypeString)"
                            )
                        }
                        .tint(.green)
                    }

                    Toggle(isOn: $security.stealthLaunchIntoNotes) {
                        NotesSettingsIconLabel(icon: "eye.slash.fill", color: .indigo, title: "Lancement furtif direct sur Notes")
                    }
                    .tint(Color(red: 0.96, green: 0.56, blue: 0.06))

                    Toggle(isOn: $security.wrongCodeOpensDecoy) {
                        NotesSettingsIconLabel(icon: "theatermasks.fill", color: .purple, title: "Code erroné ouvre Notes")
                    }
                    .tint(Color(red: 0.96, green: 0.56, blue: 0.06))

                    Picker(selection: $security.autoLockDelay) {
                        ForEach(NotesAutoLockDelay.allCases) { option in
                            Text(option.title.loc).tag(option)
                        }
                    } label: {
                        NotesSettingsIconLabel(icon: "timer", color: .red, title: "Verrouillage automatique")
                    }

                    Button(role: .destructive) {
                        showDisablePasscodeModal = true
                    } label: {
                        NotesSettingsIconLabel(icon: "lock.open.fill", color: .red, title: "Désactiver le code secret (Sans code)")
                    }
                } else {
                    HStack {
                        NotesSettingsIconLabel(icon: "lock.open.fill", color: .green, title: "Protection par code")
                        Spacer()
                        Text("Désactivée")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.secondary)
                    }

                    Button {
                        showEnablePasscodeModal = true
                    } label: {
                        NotesSettingsIconLabel(icon: "lock.shield.fill", color: Color(red: 0.98, green: 0.56, blue: 0.06), title: "Configurer un code secret")
                    }
                    .foregroundColor(.primary)

                    Button {
                        security.openLocalNotesScratchpad()
                    } label: {
                        NotesSettingsIconLabel(icon: "note.text", color: .orange, title: "Ouvrir le bloc-notes local")
                    }
                    .foregroundColor(.primary)
                }
            } header: {
                Text("Code secret")
            } footer: {
                if security.isPasscodeEnabled {
                    Text("Depuis le leurre Notes (\(localNotesStore.activeNotesCount) note\(localNotesStore.activeNotesCount > 1 ? "s" : "") stockée\(localNotesStore.activeNotesCount > 1 ? "s" : "") en local hors iCloud), saisissez votre code dans Rechercher ou tapez « code= » dans une note pour revenir ici.")
                } else {
                    Text("Vous utilisez Note's sans code secret : l'application s'ouvre directement sur vos apps. Vous pouvez activer un code ou ouvrir le bloc-notes local à tout moment.")
                }
            }

            Section {
                Toggle(isOn: $security.privacyBlurEnabled) {
                    NotesSettingsIconLabel(icon: "rectangle.portrait.on.rectangle.portrait.angled.fill", color: .teal, title: "Flou de confidentialité multitâche")
                }
                .tint(Color(red: 0.96, green: 0.56, blue: 0.06))

                NavigationLink {
                    NotesAdvancedSecurityView()
                } label: {
                    HStack {
                        NotesSettingsIconLabel(icon: "lock.shield.fill", color: .red, title: "Sécurité avancée")
                        Spacer()
                        if security.failedAttemptsSinceLastUnlock > 0 {
                            Text("\(security.failedAttemptsSinceLastUnlock)")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.red, in: Capsule())
                        }
                    }
                }
            } header: {
                Text("Confidentialité & protection")
            } footer: {
                Text("Flou dans le sélecteur d'apps (avec ou sans code secret), protection contre l'enregistrement d'écran, verrouillage après capture, délai progressif après erreurs et journal des tentatives.")
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Sécurité & contrôle parental")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showChangePasscodeModal) {
            ZStack(alignment: .topTrailing) {
                PasscodeLockView(mode: .changePasscode {
                    showChangePasscodeModal = false
                    successInfo = "Votre code secret a bien été mis à jour."
                    successShow = true
                })
                modalCloseButton { showChangePasscodeModal = false }
            }
        }
        .fullScreenCover(isPresented: $showEnablePasscodeModal) {
            ZStack(alignment: .topTrailing) {
                PasscodeLockView(mode: .enableNewPasscode {
                    showEnablePasscodeModal = false
                    successInfo = "Protection par code secret activée."
                    successShow = true
                })
                modalCloseButton { showEnablePasscodeModal = false }
            }
        }
        .fullScreenCover(isPresented: $showDisablePasscodeModal) {
            ZStack(alignment: .topTrailing) {
                PasscodeLockView(mode: .disablePasscodeConfirm {
                    showDisablePasscodeModal = false
                    successInfo = "Code secret désactivé. Note's s'ouvre désormais directement."
                    successShow = true
                })
                modalCloseButton { showDisablePasscodeModal = false }
            }
        }
        .alert("Succès", isPresented: $successShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(successInfo.loc)
        }
    }

    private func modalCloseButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.primary.opacity(0.75))
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
        }
        .padding(.top, 16)
        .padding(.trailing, 20)
    }
}

// MARK: - Signature JIT-Less

struct NotesSigningSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @State private var certificateDataFound = false
    @State private var store: Store = .Unknown

    @State private var errorShow = false
    @State private var errorInfo = ""
    @State private var successShow = false
    @State private var successInfo = ""
    @State private var exportShareURL: URL? = nil
    @State private var showExportShareSheet = false

    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()

    private let storeName = LCUtils.getStoreName()

    init() {
        _certificateDataFound = State(initialValue: LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }

    var body: some View {
        List {
            if sharedModel.multiLCStatus != 2 {
                Section {
                    HStack {
                        NotesSettingsIconLabel(
                            icon: certificateDataFound ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                            color: certificateDataFound ? .green : .orange,
                            title: "État JIT-Less"
                        )
                        Spacer()
                        Text(certificateDataFound ? "Certificat actif" : "Non configuré")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(certificateDataFound ? .green : .orange)
                    }

                    if !certificateDataFound {
                        Button {
                            Task { await importCertificate() }
                        } label: {
                            NotesSettingsIconLabel(icon: "doc.badge.key.fill", color: .blue, title: "Importer un certificat (.p12)")
                        }
                        .foregroundColor(.primary)
                    } else {
                        Button(role: .destructive) {
                            Task { await removeCertificate() }
                        } label: {
                            NotesSettingsIconLabel(icon: "trash.fill", color: .red, title: "Supprimer le certificat")
                        }
                    }

                    Button {
                        Task { await exportCertificate() }
                    } label: {
                        NotesSettingsIconLabel(icon: "square.and.arrow.up.fill", color: .green, title: "Exporter le certificat de signature (.p12)")
                    }
                    .foregroundColor(.primary)

                    if store == .AltStore || store == .SideStore {
                        Button {
                            Task { await importCertificateFromSideStore() }
                        } label: {
                            NotesSettingsIconLabel(
                                icon: "arrow.triangle.2.circlepath.circle.fill",
                                color: .indigo,
                                title: certificateDataFound
                                    ? "Actualiser le certificat (\(storeName))"
                                    : "Importer depuis \(storeName)"
                            )
                        }
                        .foregroundColor(.primary)
                    }

                    NavigationLink {
                        LCJITLessDiagnoseView()
                    } label: {
                        NotesSettingsIconLabel(icon: "stethoscope", color: .mint, title: "Diagnostic JIT-Less")
                    }
                } header: {
                    Text("Certificat de signature")
                } footer: {
                    Text("Le mode JIT-Less signe automatiquement vos IPA en local avec votre certificat développeur afin de les exécuter sans ordinateur ni JIT.")
                }
            } else {
                Section {
                    Text("Cette instance secondaire utilise le certificat de l'instance principale de Note's. La signature se règle dans l'instance principale.")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                } header: {
                    Text("Signature JIT-Less")
                }
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Signature JIT-Less")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            certificateDataFound = (LCSharedUtils.certificatePassword() != nil)
        }
        .sheet(isPresented: $showExportShareSheet) {
            if let exportShareURL {
                ActivityViewController(activityItems: [exportShareURL])
            }
        }
        .alert("Erreur", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorInfo.loc)
        }
        .alert("Succès", isPresented: $successShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(successInfo.loc)
        }
        .alert("lc.settings.importCertificate".loc, isPresented: $certificateImportAlert.show) {
            Button("lc.common.ok".loc) { certificateImportAlert.close(result: true) }
            Button("lc.common.cancel".loc, role: .cancel) { certificateImportAlert.close(result: false) }
        } message: {
            Text("lc.settings.importCertificateDesc".loc)
        }
        .alert("lc.settings.removeCertificate".loc, isPresented: $certificateRemoveAlert.show) {
            Button("lc.common.ok".loc, role: .destructive) { certificateRemoveAlert.close(result: true) }
            Button("lc.common.cancel".loc, role: .cancel) { certificateRemoveAlert.close(result: false) }
        } message: {
            Text("lc.settings.removeCertificateDesc".loc)
        }
        .alert("lc.settings.importCertFromBuiltinSideStore".loc, isPresented: $certificateImportFromBuiltInSideStoreAlert.show) {
            Button("lc.common.ok".loc) { certificateImportFromBuiltInSideStoreAlert.close(result: true) }
            Button("lc.common.cancel".loc, role: .cancel) { certificateImportFromBuiltInSideStoreAlert.close(result: false) }
        } message: {
            Text("lc.settings.importCertFromBuiltinSideStoreDesc".loc)
        }
        .betterFileImporter(
            isPresented: $certificateImportFileAlert.show,
            types: [.p12],
            multiple: false,
            callback: { urls in certificateImportFileAlert.close(result: urls.first) },
            onDismiss: { certificateImportFileAlert.close(result: nil) }
        )
        .textFieldAlert(
            isPresented: $certificateImportPasswordAlert.show,
            title: "lc.settings.importCertificateInputPassword".loc,
            text: $certificateImportPasswordAlert.initVal,
            placeholder: "Mot de passe du certificat",
            action: { certificateImportPasswordAlert.close(result: $0) },
            actionCancel: { _ in
                certificateImportPasswordAlert.close(result: nil)
                certificateImportPasswordAlert.show = false
            }
        )
    }

    private func importCertificate() async {
        guard let doImport = await certificateImportAlert.open(), doImport else { return }
        guard let certificateURL = await certificateImportFileAlert.open() else { return }
        guard let certificatePassword = await certificateImportPasswordAlert.open() else { return }

        let certificateData: Data
        do {
            certificateData = try Data(contentsOf: certificateURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }

        guard LCUtils.getCertTeamId(withKeyData: certificateData, password: certificatePassword) != nil else {
            errorInfo = "lc.settings.invalidCertError".loc
            errorShow = true
            return
        }

        LCSharedUtils.storeCertificate(data: certificateData, password: certificatePassword)
        certificateDataFound = true
        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
    }

    private func importCertificateFromSideStore() async {
        if UserDefaults.sideStoreExist() {
            if let ans = await certificateImportFromBuiltInSideStoreAlert.open(), ans {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificate",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                guard status == errSecSuccess, let data = item as? Data else {
                    errorInfo = status == errSecItemNotFound
                        ? "lc.settings.importCertFromBuiltinSideStore.certNotFounndErr".loc
                        : "Erreur trousseau (\(status))"
                    errorShow = true
                    return
                }

                let passwordQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificatePassword",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                var passwordItem: CFTypeRef?
                var password = ""
                if SecItemCopyMatching(passwordQuery as CFDictionary, &passwordItem) == errSecSuccess,
                   let pwdData = passwordItem as? Data,
                   let pwd = String(data: pwdData, encoding: .utf8) {
                    password = pwd
                }
                onSideStoreCertificateCallback(certificateData: data, password: password)
                return
            }
        }

        let storeScheme = (store == .AltStore) ? "altstore-classic" : "sidestore"
        guard let url = URL(string: "\(storeScheme)://certificate?callback_template=livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29") else {
            return
        }
        await UIApplication.shared.open(url)
    }

    private func onSideStoreCertificateCallback(certificateData: Data, password: String) {
        LCSharedUtils.storeCertificate(data: certificateData, password: password)
        certificateDataFound = true
        successInfo = "Certificat importé avec succès."
        successShow = true
    }

    private func removeCertificate() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else { return }
        LCSharedUtils.removeStoredCertificate()
        certificateDataFound = false
        UserDefaults.standard.set(nil, forKey: "LCAppGroupID")
    }

    private func exportCertificate() async {
        let pair = LCSharedUtils.certificatePair()
        guard let data = pair?["data"] as? Data, !data.isEmpty else {
            errorInfo = "Aucun certificat de signature à exporter. Importe d'abord un certificat."
            errorShow = true
            return
        }
        let password = (pair?["password"] as? String) ?? ""
        do {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Export", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmm"
            let name = "Certificat-Notes-\(formatter.string(from: Date())).p12"
            let url = dir.appendingPathComponent(name)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            exportShareURL = url
            successInfo = "Certificat exporté : « \(name) » dans le dossier Export de l'app."
            if password.isEmpty {
                successInfo += "\nMot de passe : aucun."
            } else {
                successInfo += "\nMot de passe : \(password)"
            }
            successShow = true
            showExportShareSheet = true
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }
}

// MARK: - Apps & exécution (regroupement)

struct NotesAppsSettingsView: View {
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .BuiltIn
    @State private var certificateDataFound = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    NotesExecutionSettingsView()
                } label: {
                    NotesSettingsMenuLabel(
                        icon: "bolt.fill",
                        color: .yellow,
                        title: "Exécution & multitâche",
                        value: jitEnabler.displayName
                    )
                }

                NavigationLink {
                    NotesSigningSettingsView()
                } label: {
                    NotesSettingsMenuLabel(
                        icon: "checkmark.seal.fill",
                        color: certificateDataFound ? .green : .orange,
                        title: "Signature JIT-Less",
                        value: certificateDataFound ? "Certificat actif" : "Non configuré"
                    )
                }
            } header: {
                Text("Exécution des apps")
            } footer: {
                Text("Moteur JIT, fenêtres multitâche, plusieurs Note's sur le même iPhone et signature locale des IPA avec un certificat développeur.")
            }

            Section {
                NavigationLink {
                    NotesToolsSettingsView()
                } label: {
                    NotesSettingsMenuLabel(icon: "terminal.fill", color: .orange, title: "Débogage & Android")
                }

                NavigationLink {
                    NotesBehaviorSettingsView()
                } label: {
                    NotesSettingsMenuLabel(icon: "switch.2", color: .teal, title: "Comportement")
                }
            } header: {
                Text("Outils & comportement")
            } footer: {
                Text("Outils de débogage, JIT, VPN de boucle locale, Android, lancement des apps sans confirmation et notifications.")
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Apps & exécution")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            certificateDataFound = (LCSharedUtils.certificatePassword() != nil)
        }
    }
}

// MARK: - Exécution & multitâche

struct NotesExecutionSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) private var sideJITServerAddress: String = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) private var deviceUDID: String = ""
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .BuiltIn
    @AppStorage("notes.jitScriptMode") private var jitScriptModeRaw: String = JITScriptMode.auto.rawValue
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) private var selected32BitEmulator: String = ""

    @AppStorage("LCLoadTweaksToSelf") private var injectToLCItself = false
    @AppStorage("LCIgnoreJITOnLaunch") private var ignoreJITOnLaunch = false
    @AppStorage("LCKeepSelectedWhenQuit") private var keepSelectedWhenQuit = false
    @AppStorage("LCWaitForDebugger") private var waitForDebugger = false
    @AppStorage("LCSharePrivateDataWithLiveProcess") private var sharePrivateDataWithLiveProcess = false
    @AppStorage("BKNoWatchdogs") private var disableLiveProcessWatchdog = false

    private let store = LCUtils.store()

    var body: some View {
        List {
            Section {
                if #available(iOS 16.1, *) {
                    NavigationLink {
                        LCMultitaskSettingView()
                    } label: {
                        NotesSettingsIconLabel(icon: "macwindow.on.rectangle", color: .purple, title: "Multitâche & Fenêtres PiP")
                    }
                }

                if (store != .Unknown && store != .ADP) || LCUtils.isAppGroupAltStoreLike() {
                    NavigationLink {
                        LCMultiLCManagementView()
                    } label: {
                        NotesSettingsIconLabel(
                            icon: "square.on.square.dashed",
                            color: .cyan,
                            title: sharedModel.multiLCStatus == 2 ? "Instance secondaire" : "Multiples Note's"
                        )
                    }
                    .disabled(sharedModel.multiLCStatus == 2)
                }
            } header: {
                Text("Multitâche & instances")
            } footer: {
                Text("Fenêtres flottantes et PiP, et gestion de plusieurs Note's sur le même iPhone (apps partagées, certificat commun).")
            }

            Section {
                Picker(selection: $jitEnabler) {
                    ForEach(JITEnablerType.allCases) { enablerType in
                        Text(enablerType.displayName).tag(enablerType)
                    }
                } label: {
                    NotesSettingsIconLabel(icon: "bolt.fill", color: .yellow, title: "Moteur JIT")
                }

                Text("Choisis le moteur qui active le JIT au lancement d'une app. « Moteur intégré (Note's) » active le JIT directement depuis Note's, sans app externe : appairage et VPN Note's (boucle locale) requis (onglet Outils ou Réglages › Apps & exécution › Débogage & Android). Les autres moteurs ouvrent une app externe (StikDebug, SideStore…).")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Picker(selection: Binding(
                    get: { JITScriptMode(rawValue: jitScriptModeRaw) ?? .auto },
                    set: { jitScriptModeRaw = $0.rawValue }
                )) {
                    ForEach(JITScriptMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                } label: {
                    NotesSettingsIconLabel(icon: "curlybraces", color: .orange, title: "Mode de script JIT (avancé)")
                }

                Text((JITScriptMode(rawValue: jitScriptModeRaw) ?? .auto).detail)
                    .font(.caption)
                    .foregroundColor(.secondary)

                if jitEnabler == .SideJITServer || jitEnabler == .JITStreamerEBLegacy {
                    HStack {
                        Text("Serveur JIT")
                        Spacer()
                        TextField(
                            jitEnabler == .SideJITServer ? "http://x.x.x.x:8080" : "http://[fd00::]:9172",
                            text: $sideJITServerAddress
                        )
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    }
                }

                if jitEnabler == .SideJITServer {
                    HStack {
                        Text("UDID")
                        Spacer()
                        TextField("UDID de l'appareil", text: $deviceUDID)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }
                }

                if !sharedModel.arm32EmuApps.isEmpty {
                    Picker(selection: $selected32BitEmulator) {
                        Text("Aucun").tag("")
                        ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                            Text(app.appInfo.displayName()).tag(app.appInfo.relativeBundlePath!)
                        }
                    } label: {
                        NotesSettingsIconLabel(icon: "cpu", color: .gray, title: "Émulateur 32-bit")
                    }
                }
            } header: {
                Text("Moteur JIT")
            }

            if sharedModel.developerMode {
                Section {
                    Toggle("Injecter les tweaks dans l'hôte", isOn: $injectToLCItself)
                    Toggle("Ignorer JIT au lancement", isOn: $ignoreJITOnLaunch)
                    Toggle("Garder l'app sélectionnée en quittant", isOn: $keepSelectedWhenQuit)
                    Toggle("Attendre le débogueur", isOn: $waitForDebugger)
                    Toggle("Partager les données privées avec LiveProcess", isOn: $sharePrivateDataWithLiveProcess)
                    Toggle("Désactiver le watchdog LiveProcess", isOn: $disableLiveProcessWatchdog)
                    Button("Réinitialiser le cache des symboles") {
                        LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
                    }
                } header: {
                    Text("Options Développeur")
                }
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Exécution & multitâche")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Débogage & Android

struct NotesToolsSettingsView: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    ModernStikToolsView()
                } label: {
                    NotesSettingsIconLabel(icon: "terminal.fill", color: .orange, title: "Outils de débogage & JIT")
                }
                NavigationLink {
                    VPNNoteView()
                } label: {
                    NotesSettingsIconLabel(icon: "shield.lefthalf.filled", color: .blue, title: "VPN Note's (boucle locale)")
                }
                NavigationLink {
                    ModernAndroidView()
                } label: {
                    NotesSettingsIconLabel(icon: "gamecontroller.fill", color: .green, title: "Android")
                }
            } header: {
                Text("Débogage & Android")
            } footer: {
                Text("Appairage sur l'appareil, JIT, console, processus, infos appareil, simulation GPS, scripts, profils et bibliothèque Android — tout est intégré à Note's.")
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Débogage & Android")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Comportement

struct NotesBehaviorSettingsView: View {
    @AppStorage("LCSwitchAppWithoutAsking") private var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking") private var silentOpenWebPage = false
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) private var dontSignApp = false

    @State private var successShow = false
    @State private var successInfo = ""
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @AppStorage("notes.fixGuestLocalNotifications") private var guestNotifications = true

    var body: some View {
        List {
            Section {
                Toggle(isOn: $silentSwitchApp) {
                    NotesSettingsIconLabel(icon: "arrow.left.arrow.right.square.fill", color: .teal, title: "Changement d'app sans confirmation")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $silentOpenWebPage) {
                    NotesSettingsIconLabel(icon: "safari.fill", color: .blue, title: "Ouverture de liens directe")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $dontSignApp) {
                    NotesSettingsIconLabel(icon: "nosign", color: .secondary, title: "Ne pas signer automatiquement")
                }
                .tint(NotesPalette.accent)
            } header: {
                Text("Lancement des apps")
            } footer: {
                Text("Ces options évitent les demandes de confirmation quand tu changes d'app ou ouvres un lien, et permettent d'importer une IPA déjà signée sans la re-signer.")
            }

            Section {
                HStack {
                    NotesSettingsIconLabel(icon: "bell.fill", color: .orange, title: "Autorisation")
                    Spacer()
                    Text(notificationStatusText)
                        .font(.footnote)
                        .foregroundColor(notificationStatusColor)
                }
                if notificationStatus == .notDetermined {
                    Button {
                        requestNotifications()
                    } label: {
                        NotesSettingsIconLabel(icon: "bell.badge.fill", color: .green, title: "Autoriser les notifications")
                    }
                    .foregroundColor(.primary)
                }
                if notificationStatus == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        NotesSettingsIconLabel(icon: "gearshape.fill", color: .gray, title: "Autoriser dans Réglages")
                    }
                    .foregroundColor(.primary)
                }
                Button {
                    sendTestNotification()
                } label: {
                    NotesSettingsIconLabel(icon: "paperplane.fill", color: .blue, title: "Envoyer une notification de test")
                }
                .foregroundColor(.primary)

                Toggle(isOn: $guestNotifications) {
                    NotesSettingsIconLabel(icon: "app.badge.fill", color: .purple, title: "Notifications locales des apps")
                }
                .tint(NotesPalette.accent)
                .onChange(of: guestNotifications) { enabled in
                    NotesGuestNotificationSettings.applyToAllApps(enabled)
                }

                Button {
                    clearNotifications()
                } label: {
                    NotesSettingsIconLabel(icon: "bell.slash.fill", color: .red, title: "Effacer les notifications & badges")
                }
                .foregroundColor(.primary)
            } header: {
                Text("Notifications")
            } footer: {
                Text("Note's t'envoie une notification pour les demandes et alertes du contrôle parental, et les apps lancées dans Note's peuvent afficher leurs notifications locales (elles apparaissent au nom de Note's). Sans compte développeur payant, iOS n'autorise pas les vraies notifications push : Note's vérifie le serveur quand il est ouvert et, au mieux, quand iOS le réveille en arrière-plan.")
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Comportement")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Succès", isPresented: $successShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(successInfo)
        }
        .onAppear {
            refreshNotificationStatus()
            guestNotifications = NotesGuestNotificationSettings.isEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshNotificationStatus()
        }
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: return "Autorisées"
        case .denied: return "Refusées"
        case .notDetermined: return "Pas encore demandé"
        @unknown default: return "Inconnu"
        }
    }

    private var notificationStatusColor: Color {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: return .green
        case .denied: return .red
        default: return .orange
        }
    }

    private func refreshNotificationStatus() {
        NotesNotificationManager.shared.fetchAuthorizationStatus { status in
            notificationStatus = status
        }
    }

    private func requestNotifications() {
        NotesNotificationManager.shared.requestAuthorizationIfNeeded { granted in
            refreshNotificationStatus()
            successInfo = granted ? "Notifications autorisées." : "Notifications refusées : autorise-les dans Réglages › Note's › Notifications."
            successShow = true
        }
    }

    private func sendTestNotification() {
        NotesNotificationManager.shared.requestAuthorizationIfNeeded { granted in
            if granted {
                NotesNotificationManager.shared.post(identifier: "notes-test-\(UUID().uuidString)", title: "Note's", body: "Les notifications de Note's fonctionnent.")
                successInfo = "Notification de test envoyée. Si Note's est ouvert, elle s'affiche en bannière."
            } else {
                successInfo = "Autorise les notifications pour Note's dans Réglages avant le test."
            }
            refreshNotificationStatus()
            successShow = true
        }
    }

    private func clearNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        if #available(iOS 16.0, *) {
            center.setBadgeCount(0)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
        successInfo = "Notifications effacées."
        successShow = true
    }
}

// MARK: - Sauvegarde, serveur & stockage

struct NotesBackupSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var sync = NotesAutoBackupManager.shared
    @State private var showServerGuide = false
    @State private var destination: StorageDestination? = nil
    @State private var pendingDestination: StorageDestination? = nil

    private enum StorageDestination: String, Identifiable {
        case storageManagement
        case cleaner
        case dataManagement
        var id: String { rawValue }
    }

    var body: some View {
        List {
            connectionSection
            serverSetupSection
            autoBackupSection
            storageSection
            #if !NOTES_IOS15
            LCDataTransferSection()
            #endif
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Sauvegarde, serveur & stockage")
        .navigationBarTitleDisplayMode(.inline)
        .background(
            Group {
                NavigationLink(
                    isActive: Binding(
                        get: { destination == .storageManagement || destination == .cleaner || destination == .dataManagement },
                        set: { if !$0 { destination = nil } }
                    )
                ) {
                    storageDestinationView
                } label: {
                    EmptyView()
                }
                .hidden()
            }
        )
        .onAppear {
            if sync.isServerConfigured {
                sync.checkServerConnection()
            }
        }
        .sheet(isPresented: $showServerGuide) {
            NotesServerGuideView()
        }
    }

    // MARK: - Connexion au serveur

    private var serverStatusText: String {
        switch sync.serverState {
        case .notConfigured: return "Non configuré"
        case .checking: return "Vérification…"
        case .connected: return "Connecté"
        case .notAuthorized: return "Code refusé"
        case .unreachable: return "Non connecté"
        }
    }

    private var serverStatusColor: Color {
        switch sync.serverState {
        case .connected: return .green
        case .checking: return .blue
        case .notAuthorized, .unreachable: return .orange
        case .notConfigured: return .gray
        }
    }

    private var connectionSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(
                        LinearGradient(
                            colors: sync.isServerConnected
                                ? [Color(red: 0.12, green: 0.66, blue: 0.38), Color(red: 0.08, green: 0.52, blue: 0.34)]
                                : [Color(red: 0.16, green: 0.52, blue: 1.0), Color(red: 0.36, green: 0.28, blue: 0.94)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Serveur de synchronisation")
                        .font(.system(size: 16, weight: .semibold))
                    if sync.isServerConfigured {
                        Text(sync.serverURL)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("Adresse et code d'accès à renseigner")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Circle()
                        .fill(serverStatusColor)
                        .frame(width: 8, height: 8)
                    Text(serverStatusText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(serverStatusColor)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 2)

            if sync.serverState != .connected && !sync.serverStateDetail.isEmpty {
                Text(sync.serverStateDetail)
                    .font(.system(size: 12.5))
                    .foregroundColor(sync.serverState == .unreachable || sync.serverState == .notAuthorized ? .orange : .secondary)
            }

            NavigationLink {
                NotesSyncSettingsView()
            } label: {
                NotesSettingsMenuLabel(
                    icon: "slider.horizontal.3",
                    color: .blue,
                    title: "Connexion & synchronisation",
                    value: serverStatusText
                )
            }
        } header: {
            Text("Connexion au serveur")
        } footer: {
            Text(sync.isServerConnected
                 ? "Serveur connecté : la sauvegarde et la synchronisation passent par ton serveur Note's."
                 : "Serveur non connecté : la sauvegarde est grisée. Ouvre « Connexion & synchronisation », entre l'adresse et le code d'accès, puis appuie sur « Tester la connexion ». Tout passe par le serveur Note's, jamais par iCloud.")
        }
    }

    // MARK: - Mise en place du serveur

    private var serverSetupSection: some View {
        Section {
            Button {
                showServerGuide = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color(red: 0.98, green: 0.56, blue: 0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Guide d'installation serveur")
                            .font(.system(size: 16, weight: sync.isServerConnected ? .regular : .bold))
                            .foregroundColor(.primary)
                        Text("Commande unique à copier ou partager : HTTPS, service durci, démarrage automatique")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(.plain)
        } header: {
            Text("Mise en place du serveur")
        } footer: {
            Text("Ouvre le guide pour obtenir la commande d'installation en une ligne : elle installe le serveur, active HTTPS avec Let's Encrypt quand un domaine est donné, durcit le service et l'active au démarrage du serveur. La commande se copie ou se partage (AirDrop, Messages…).")
        }
    }

    private var autoBackupSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { sync.isEnabled },
                set: { sync.setEnabled($0) }
            )) {
                NotesSettingsIconLabel(icon: "arrow.triangle.2.circlepath.circle.fill", color: .blue, title: "Sauvegarde automatique à chaque modification")
            }
            .tint(NotesPalette.accent)
            .disabled(!sync.isServerConnected || !sync.isServerConfigured)
            .opacity(sync.isServerConnected ? 1 : 0.55)

            if sync.isSyncing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(sync.progressText.isEmpty ? "Synchronisation…" : sync.progressText)
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                }
            } else {
                Button {
                    sync.syncNow()
                } label: {
                    NotesSettingsIconLabel(icon: "arrow.clockwise.circle.fill", color: .green, title: "Synchroniser maintenant")
                }
                .foregroundColor(.primary)
                .disabled(!sync.isServerConfigured)
            }

            if sync.pendingChanges && sync.isEnabled && sync.isServerConfigured {
                Text("Modifications en attente de copie…")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
            }

            if !sync.isSyncing {
                if let error = sync.lastError, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !sync.lastSummary.isEmpty {
                    HStack {
                        NotesSettingsIconLabel(icon: "checkmark.circle.fill", color: .teal, title: "Dernier résultat")
                        Spacer()
                        Text(sync.lastSummary)
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        } header: {
            Text("Sauvegarde automatique")
        } footer: {
            Text(sync.isServerConnected
                 ? "La sauvegarde et la synchronisation se font dès la première connexion, puis uniquement quand les données changent. À chaque ouverture, Note's vérifie si le dossier de données est à jour : si c'est le cas, il ne fait rien ; sinon, il se met à jour. La copie locale « Sauvegardes › Synchronisation » suit en miroir pour Fichiers. « Synchroniser maintenant » relance immédiatement la vérification et l'échange avec le serveur."
                 : "Serveur configuré mais non connecté : la sauvegarde automatique est grisée. « Synchroniser maintenant » teste la connexion et lance la synchronisation immédiatement ; le résultat ou l'erreur s'affiche ci-dessous.")
        }
    }

    // MARK: - Stockage (contenu de l'ancien sous-menu, intégré ici)

    private var storageSection: some View {
        Section {
            if sharedModel.multiLCStatus != 2 {
                Button {
                    requestOpen(.storageManagement)
                } label: {
                    NotesSettingsIconLabel(icon: "internaldrive.fill", color: .gray, title: "Gestion du stockage")
                }
                .foregroundColor(.primary)
            }

            Button {
                requestOpen(.cleaner)
            } label: {
                NotesSettingsIconLabel(icon: "sparkles", color: .pink, title: "Espace & nettoyage rapide")
            }
            .foregroundColor(.primary)

            Button {
                requestOpen(.dataManagement)
            } label: {
                NotesSettingsIconLabel(icon: "folder.fill", color: .blue, title: "Répertoires et nettoyage avancé")
            }
            .foregroundColor(.primary)
        } header: {
            Text("Stockage")
        } footer: {
            Text("Gestion du stockage : espace utilisé par les apps, les données, les groupes d'apps et les tweaks, avec détail et purge des données « Autres ». Nettoyage rapide : caches temporaires. Répertoires : dossiers de Note's, corbeille de clés et déplacement des données.")
        }
    }

    @ViewBuilder
    private var storageDestinationView: some View {
        switch destination {
        case .storageManagement:
            LCStorageManagementView()
        case .cleaner:
            NotesStorageCleanerView()
        case .dataManagement:
            LCDataManagementView()
        default:
            EmptyView()
        }
    }

    @MainActor
    private func requestOpen(_ target: StorageDestination) {
        pendingDestination = target
        Task { @MainActor in
            if await notesRequireParentalAuthorization(for: .changeSettings) {
                destination = pendingDestination
            }
            pendingDestination = nil
        }
    }
}

// MARK: - Connexion & synchronisation (sous-menu)

struct NotesSyncSettingsView: View {
    @ObservedObject private var sync = NotesAutoBackupManager.shared
    @State private var serverURLInput = ""
    @State private var serverTokenInput = ""

    private static let lastSyncFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .short
        f.timeStyle = .medium
        return f
    }()

    var body: some View {
        List {
            connectionSection
            serverSyncSection
            statusSection
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Connexion & synchronisation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            serverURLInput = sync.serverURL
            serverTokenInput = sync.serverToken
        }
    }

    private var serverStatusText: String {
        switch sync.serverState {
        case .notConfigured: return "Non configuré"
        case .checking: return "Vérification…"
        case .connected: return "Connecté"
        case .notAuthorized: return "Code refusé"
        case .unreachable: return "Non connecté"
        }
    }

    private var serverStatusColor: Color {
        switch sync.serverState {
        case .connected: return .green
        case .checking: return .blue
        case .notAuthorized, .unreachable: return .orange
        case .notConfigured: return .gray
        }
    }

    private var showsInsecureHTTPWarning: Bool {
        let s = sync.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard s.hasPrefix("http://"), let host = URL(string: s)?.host else { return false }
        return host != "localhost" && host != "127.0.0.1" && host != "::1"
    }

    private var connectionSection: some View {
        Section {
            HStack(spacing: 10) {
                NotesSettingsIconLabel(icon: "server.rack", color: serverStatusColor, title: "Serveur de synchronisation")
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(serverStatusColor)
                        .frame(width: 8, height: 8)
                    Text(serverStatusText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(serverStatusColor)
                }
            }

            if sync.serverState != .connected && !sync.serverStateDetail.isEmpty {
                Text(sync.serverStateDetail)
                    .font(.system(size: 12.5))
                    .foregroundColor(sync.serverState == .unreachable || sync.serverState == .notAuthorized ? .orange : .secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Adresse du serveur")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                TextField("https://sync.exemple.com", text: $serverURLInput)
                    .font(.system(size: 15, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    Text("Code d'accès")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("Trousseau de l'iPhone")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                SecureField("Code affiché par l'installateur", text: $serverTokenInput)
                    .font(.system(size: 15, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Button {
                sync.saveServerConfig(url: serverURLInput, token: serverTokenInput)
            } label: {
                if sync.serverState == .checking {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Test de la connexion…")
                            .font(.system(size: 15, weight: .semibold))
                    }
                } else {
                    NotesSettingsIconLabel(icon: "network", color: .blue, title: "Tester la connexion")
                }
            }
            .foregroundColor(.primary)
            .disabled(sync.serverState == .checking || serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if showsInsecureHTTPWarning {
                Label("Adresse en HTTP simple : le code d'accès circule sans chiffrement sur le réseau. Utilise HTTPS (domaine + Let's Encrypt) pour un serveur exposé sur Internet.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Connexion au serveur")
        } footer: {
            Text("Entre l'adresse affichée par l'installateur et le code d'accès, puis appuie sur « Tester la connexion ». Le code d'accès est gardé dans le trousseau de l'iPhone, pas dans les réglages en clair.")
        }
    }

    private var serverSyncSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { sync.serverAutoSync },
                set: { sync.setServerAutoSync($0) }
            )) {
                NotesSettingsIconLabel(icon: "arrow.triangle.2.circlepath", color: .teal, title: "Synchronisation automatique avec le serveur")
            }
            .tint(NotesPalette.accent)
            .disabled(!sync.isServerConnected)
            .opacity(sync.isServerConnected ? 1 : 0.55)

            if sync.serverIsSyncing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Synchronisation avec le serveur…")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                }
            } else {
                Button {
                    sync.syncServerNow()
                } label: {
                    NotesSettingsIconLabel(icon: "arrow.up.arrow.down.circle.fill", color: .green, title: "Synchroniser avec le serveur maintenant")
                }
                .foregroundColor(.primary)
                .disabled(!sync.isServerConfigured)
                .opacity(sync.isServerConfigured ? 1 : 0.55)
            }

            HStack {
                NotesSettingsIconLabel(icon: "clock.arrow.circlepath", color: .gray, title: "Dernier échange")
                Spacer()
                Text(sync.serverLastSyncDate.map { Self.lastSyncFormatter.string(from: $0) } ?? "Jamais")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            HStack {
                NotesSettingsIconLabel(icon: "list.bullet", color: .teal, title: "Résultat du serveur")
                Spacer()
                Text(sync.serverLastSummary.isEmpty ? "—" : sync.serverLastSummary)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            HStack {
                NotesSettingsIconLabel(icon: "doc.on.doc.fill", color: .purple, title: "Fichiers sur le serveur")
                Spacer()
                Text("\(sync.serverFileCount)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
            }

            if let error = sync.serverLastError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Synchronisation serveur")
        } footer: {
            Text(sync.isServerConnected
                 ? "Serveur connecté : la sauvegarde et la synchronisation se font dès la première connexion, puis uniquement quand les données changent. À chaque ouverture, Note's vérifie si le dossier de données est à jour : si c'est le cas, il ne fait rien ; sinon, il se met à jour. En cas de modification des deux côtés, la version la plus récente gagne et l'autre est conservée dans un fichier « conflit »."
                 : "Serveur non connecté : la synchronisation automatique est grisée. Entre l'adresse et le code d'accès ci-dessus, puis appuie sur « Tester la connexion » ou « Synchroniser avec le serveur maintenant ».")
        }
    }

    private var statusSection: some View {
        Section {
            HStack {
                NotesSettingsIconLabel(icon: "clock.arrow.circlepath", color: .gray, title: "Dernière sauvegarde")
                Spacer()
                Text(sync.lastSyncDate.map { Self.lastSyncFormatter.string(from: $0) } ?? "Jamais")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            if !sync.lastSummary.isEmpty {
                HStack {
                    NotesSettingsIconLabel(icon: "list.bullet", color: .teal, title: "Dernier résultat")
                    Spacer()
                    Text(sync.lastSummary)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }

            if let error = sync.lastError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.red)
            }

            HStack {
                NotesSettingsIconLabel(icon: "doc.on.doc.fill", color: .purple, title: "Fichiers suivis")
                Spacer()
                Text("\(sync.lastScanFileCount)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
            }

            HStack {
                NotesSettingsIconLabel(icon: "arrow.up.circle.fill", color: .green, title: "Copiés / reçus (dernière passe)")
                Spacer()
                Text("\(sync.totalPushed) / \(sync.totalPulled)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
            }

            HStack {
                NotesSettingsIconLabel(icon: "folder.fill", color: .blue, title: "Copie locale")
                Spacer()
                Text("Sauvegardes/\(NotesAutoBackupManager.syncFolderName)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("État de la sauvegarde")
        } footer: {
            Text("Sont suivis : Documents (apps, données des apps, tweaks, scripts, exports), le dossier partagé entre les Note's et Application Support (notes locales, fonds d'écran, contrôle parental, coffre…). Sont ignorés : caches, fichiers temporaires, corbeille et le dossier Sauvegardes lui-même. La copie locale est toujours visible dans Fichiers › Note's › Sauvegardes › Synchronisation.")
        }
    }
}

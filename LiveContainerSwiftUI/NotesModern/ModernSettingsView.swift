//
//  ModernSettingsView.swift
//  Note's
//
//  Unified Apple iOS Settings Screen (Security, Local Notes Decoy, JIT-Less, Multitask & Storage)
//

import Foundation
import Security
import SwiftUI
import UIKit
import UserNotifications

struct ModernSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var security = NotesSecurityManager.shared
    @ObservedObject private var localNotesStore = LocalNotesStore.shared

    @State private var certificateDataFound = false
    @State private var store: Store = .Unknown
    @State private var isViewAppeared = false

    @State private var showChangePasscodeModal = false
    @State private var showOriginalLCSettings = false
    @State private var showEnablePasscodeModal = false
    @State private var showDisablePasscodeModal = false
    @State private var errorShow = false
    @State private var errorInfo = ""
    @State private var successShow = false
    @State private var successInfo = ""
    @State private var showWhatsNewSheet = false
    @State private var exportShareURL: URL? = nil
    @State private var showExportShareSheet = false

    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()

    @AppStorage("LCFrameShortcutIcons") private var frameShortIcon = false
    @AppStorage("LCSwitchAppWithoutAsking") private var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking") private var silentOpenWebPage = false
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) private var dontSignApp = false
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) private var strictHiding = false
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false

    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) private var sideJITServerAddress: String = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) private var deviceUDID: String = ""
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .StikJIT
    @AppStorage("notes.jitScriptMode") private var jitScriptModeRaw: String = JITScriptMode.auto.rawValue
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) private var selected32BitEmulator: String = ""

    // Developer Settings
    @AppStorage("LCLoadTweaksToSelf") private var injectToLCItself = false
    @AppStorage("LCIgnoreJITOnLaunch") private var ignoreJITOnLaunch = false
    @AppStorage("LCKeepSelectedWhenQuit") private var keepSelectedWhenQuit = false
    @AppStorage("LCWaitForDebugger") private var waitForDebugger = false
    @AppStorage("LCSharePrivateDataWithLiveProcess") private var sharePrivateDataWithLiveProcess = false
    @AppStorage("BKNoWatchdogs") private var disableLiveProcessWatchdog = false

    private let storeName = LCUtils.getStoreName()

    init() {
        _certificateDataFound = State(initialValue: LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()

                List {
                    // MARK: 0. Hero Profile Banner
                    Section {
                        HStack(spacing: 15) {
                            Image("NotesBrandIcon")
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .scaleEffect(1.08)
                                .frame(width: 62, height: 62)
                                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 7) {
                                    Text("Note's")
                                        .font(.system(size: 21, weight: .bold, design: .rounded))
                                    Text("2.0")
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(
                                            LinearGradient(
                                                colors: [
                                                    Color(red: 1.0, green: 0.62, blue: 0.10),
                                                    Color(red: 0.94, green: 0.44, blue: 0.02)
                                                ],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            in: Capsule()
                                        )
                                }

                                Text("\(sharedModel.apps.count + sharedModel.hiddenApps.count) app(s) • \(localNotesStore.activeNotesCount) note(s) locales")
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)

                                HStack(spacing: 6) {
                                    Label(
                                        certificateDataFound ? "JIT-Less actif" : "Sans certificat",
                                        systemImage: certificateDataFound ? "checkmark.seal.fill" : "clock.fill"
                                    )
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(certificateDataFound ? .green : .orange)

                                    Text("•")
                                        .foregroundColor(.secondary)

                                    Text(security.isPasscodeEnabled ? "Code actif" : "Sans code")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(security.isPasscodeEnabled ? .blue : .secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }

                    // MARK: 1. Appearance Mode Selector (Auto / Clair / Sombre)
                    Section {
                        HStack(spacing: 10) {
                            ForEach(NotesAppearanceMode.allCases) { mode in
                                appearanceOptionCard(mode)
                            }
                        }
                        .padding(.vertical, 6)
                    } header: {
                        Text("Thème & Apparence")
                    } footer: {
                        Text("Basculez instantanément entre le mode Automatique iOS, Clair ou Sombre sur l'ensemble de Note's et sa barre Liquid Glass.")
                    }

                    // MARK: 2. Security & Optional Passcode + Local Apple Notes
                    Section {
                        if security.isPasscodeEnabled {
                            Button {
                                security.lockNow(openDecoyDirectly: true)
                            } label: {
                                settingsLabel(
                                    icon: "note.text",
                                    color: Color(red: 0.96, green: 0.60, blue: 0.08),
                                    title: "Basculer vers le leurre Notes"
                                )
                            }

                            Button {
                                security.lockNow(openDecoyDirectly: false)
                            } label: {
                                settingsLabel(
                                    icon: "lock.fill",
                                    color: .orange,
                                    title: "Verrouiller sur le clavier secret"
                                )
                            }

                            Button {
                                showChangePasscodeModal = true
                            } label: {
                                HStack {
                                    settingsLabel(
                                        icon: "key.fill",
                                        color: .blue,
                                        title: "Modifier le code secret"
                                    )
                                    Spacer()
                                    Text("\(security.passcodeLength) chiffres")
                                        .font(.system(size: 14))
                                        .foregroundColor(.secondary)
                                }
                            }

                            if security.canUseBiometrics() {
                                Toggle(isOn: $security.biometricsEnabled) {
                                    settingsLabel(
                                        icon: security.biometricTypeString == "Touch ID" ? "touchid" : "faceid",
                                        color: .green,
                                        title: "Déverrouiller avec \(security.biometricTypeString)"
                                    )
                                }
                                .tint(.green)
                            }

                            Toggle(isOn: $security.stealthLaunchIntoNotes) {
                                settingsLabel(
                                    icon: "eye.slash.fill",
                                    color: .indigo,
                                    title: "Lancement furtif direct sur Notes"
                                )
                            }
                            .tint(Color(red: 0.96, green: 0.56, blue: 0.06))

                            Toggle(isOn: $security.wrongCodeOpensDecoy) {
                                settingsLabel(
                                    icon: "theatermasks.fill",
                                    color: .purple,
                                    title: "Code erroné ouvre Notes"
                                )
                            }
                            .tint(Color(red: 0.96, green: 0.56, blue: 0.06))

                            Picker(selection: $security.autoLockDelay) {
                                ForEach(NotesAutoLockDelay.allCases) { option in
                                    Text(option.title.loc).tag(option)
                                }
                            } label: {
                                settingsLabel(
                                    icon: "timer",
                                    color: .red,
                                    title: "Verrouillage automatique"
                                )
                            }

                            Button(role: .destructive) {
                                showDisablePasscodeModal = true
                            } label: {
                                settingsLabel(
                                    icon: "lock.open.fill",
                                    color: .red,
                                    title: "Désactiver le code secret (Sans code)"
                                )
                            }
                        } else {
                            // Mode Sans Code Actif
                            HStack {
                                settingsLabel(
                                    icon: "lock.open.fill",
                                    color: .green,
                                    title: "Protection par code"
                                )
                                Spacer()
                                Text("Désactivée")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(.secondary)
                            }

                            Button {
                                showEnablePasscodeModal = true
                            } label: {
                                settingsLabel(
                                    icon: "lock.shield.fill",
                                    color: Color(red: 0.98, green: 0.56, blue: 0.06),
                                    title: "Configurer un code secret"
                                )
                            }

                            Button {
                                security.openLocalNotesScratchpad()
                            } label: {
                                settingsLabel(
                                    icon: "note.text",
                                    color: .orange,
                                    title: "Ouvrir le bloc-notes local"
                                )
                            }
                        }

                        Toggle(isOn: $security.privacyBlurEnabled) {
                            settingsLabel(
                                icon: "rectangle.portrait.on.rectangle.portrait.angled.fill",
                                color: .teal,
                                title: "Flou de confidentialité multitâche"
                            )
                        }
                        .tint(Color(red: 0.96, green: 0.56, blue: 0.06))

                        NavigationLink {
                            NotesAdvancedSecurityView()
                        } label: {
                            HStack {
                                settingsLabel(
                                    icon: "lock.shield.fill",
                                    color: .red,
                                    title: "Sécurité avancée"
                                )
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
                        Text("Sécurité & Bloc-Notes Local")
                    } footer: {
                        if security.isPasscodeEnabled {
                            Text("Depuis le leurre Notes (\(localNotesStore.activeNotesCount) note\(localNotesStore.activeNotesCount > 1 ? "s" : "") stockée\(localNotesStore.activeNotesCount > 1 ? "s" : "") en local hors iCloud), saisissez votre code dans Rechercher ou tapez « code= » dans une note pour revenir ici.")
                        } else {
                            Text("Vous utilisez Note's sans code secret : l'application s'ouvre directement sur vos apps. Vous pouvez activer un code ou ouvrir le bloc-notes local à tout moment.")
                        }
                    }

                // MARK: 2. JIT-Less Signing & Certificate
                if sharedModel.multiLCStatus != 2 {
                    Section {
                        HStack {
                            settingsLabel(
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
                                settingsLabel(
                                    icon: "doc.badge.key.fill",
                                    color: .blue,
                                    title: "Importer un certificat (.p12)"
                                )
                            }
                        } else {
                            Button(role: .destructive) {
                                Task { await removeCertificate() }
                            } label: {
                                settingsLabel(
                                    icon: "trash.fill",
                                    color: .red,
                                    title: "Supprimer le certificat"
                                )
                            }
                        }

                        Button {
                            Task { await exportCertificate() }
                        } label: {
                            settingsLabel(
                                icon: "square.and.arrow.up.fill",
                                color: .green,
                                title: "Exporter le certificat de signature (.p12)"
                            )
                        }

                        if store == .AltStore || store == .SideStore {
                            Button {
                                Task { await importCertificateFromSideStore() }
                            } label: {
                                settingsLabel(
                                    icon: "arrow.triangle.2.circlepath.circle.fill",
                                    color: .indigo,
                                    title: certificateDataFound
                                        ? "Actualiser le certificat (\(storeName))"
                                        : "Importer depuis \(storeName)"
                                )
                            }
                        }

                        NavigationLink {
                            LCJITLessDiagnoseView()
                        } label: {
                            settingsLabel(
                                icon: "stethoscope",
                                color: .mint,
                                title: "Diagnostic JIT-Less"
                            )
                        }
                    } header: {
                        Text("Signature JIT-Less")
                    } footer: {
                        Text("Le mode JIT-Less signe automatiquement vos IPA en local avec votre certificat développeur afin de les exécuter sans ordinateur ni JIT.")
                    }
                }

                // MARK: 2b. Débogage & Android (StikKit)
                Section {
                    NavigationLink {
                        ModernStikToolsView()
                    } label: {
                        settingsLabel(
                            icon: "terminal.fill",
                            color: .orange,
                            title: "Outils de débogage & JIT"
                        )
                    }
                    NavigationLink {
                        VPNNoteView()
                    } label: {
                        settingsLabel(
                            icon: "shield.lefthalf.filled",
                            color: .blue,
                            title: "VPN Note's (boucle locale)"
                        )
                    }
                    NavigationLink {
                        ModernAndroidView()
                    } label: {
                        settingsLabel(
                            icon: "gamecontroller.fill",
                            color: .green,
                            title: "Android"
                        )
                    }
                } header: {
                    Text("Débogage & Android")
                } footer: {
                    Text("Appairage sur l'appareil, JIT, console, processus, infos appareil, simulation GPS, scripts, profils et bibliothèque Android — tout est intégré à Note's.")
                }

                // MARK: 3. Multitask, Multi-Container & JIT
                Section {
                    if #available(iOS 16.1, *) {
                        NavigationLink {
                            LCMultitaskSettingView()
                        } label: {
                            settingsLabel(
                                icon: "macwindow.on.rectangle",
                                color: .purple,
                                title: "Multitâche & Fenêtres PiP"
                            )
                        }
                    }

                    if (store != .Unknown && store != .ADP) || LCUtils.isAppGroupAltStoreLike() {
                        NavigationLink {
                            LCMultiLCManagementView()
                        } label: {
                            settingsLabel(
                                icon: "square.on.square.dashed",
                                color: .cyan,
                                title: sharedModel.multiLCStatus == 2 ? "Instance secondaire" : "Multiples Note's"
                            )
                        }
                        .disabled(sharedModel.multiLCStatus == 2)
                    }

                    Picker(selection: $jitEnabler) {
                        ForEach(JITEnablerType.allCases) { enablerType in
                            Text(enablerType.displayName).tag(enablerType)
                        }
                    } label: {
                        settingsLabel(
                            icon: "bolt.fill",
                            color: .yellow,
                            title: "Moteur JIT"
                        )
                    }

                    Text("Choisis le moteur externe qui active le JIT au lancement d'une app. Pour activer le JIT de Note's sans app externe : Outils › Activer le JIT pour Note's (appairage + boucle locale requis).")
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
                        settingsLabel(icon: "curlybraces", color: .orange, title: "Mode de script JIT (avancé)")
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
                            settingsLabel(icon: "cpu", color: .gray, title: "Émulateur 32-bit")
                        }
                    }
                } header: {
                    Text("Exécution & Multitâche")
                }

                // MARK: 4. Interface & Home Screen Customization
                Section {
                    NavigationLink {
                        NotesHomeCustomizationView()
                    } label: {
                        settingsLabel(
                            icon: "square.grid.3x3.square",
                            color: .orange,
                            title: "Personnaliser l'écran d'accueil"
                        )
                    }

                    NavigationLink {
                        NotesLanguageListView()
                    } label: {
                        HStack {
                            settingsLabel(icon: "globe", color: .blue, title: "Langue")
                            Spacer()
                            Text(verbatim: NotesLanguageManager.currentDisplayName)
                                .font(.system(size: 15))
                                .foregroundColor(.secondary)
                        }
                    }

                    Picker(selection: $security.wallpaperTheme) {
                        ForEach(NotesWallpaperTheme.allCases) { theme in
                            Text(theme.title.loc).tag(theme)
                        }
                    } label: {
                        settingsLabel(
                            icon: "sparkles",
                            color: .pink,
                            title: "Fond d'écran Apps"
                        )
                    }

                    if #available(iOS 18.0, *) {
                        Toggle(isOn: $darkModeIcon) {
                            settingsLabel(
                                icon: "moon.stars.fill",
                                color: .indigo,
                                title: "Icônes d'apps en mode sombre"
                            )
                        }
                    }

                    Toggle(isOn: $frameShortIcon) {
                        settingsLabel(
                            icon: "app.badge",
                            color: .orange,
                            title: "Encadrer les raccourcis WebClip"
                        )
                    }

                    if sharedModel.isHiddenAppUnlocked {
                        Toggle(isOn: $strictHiding) {
                            settingsLabel(
                                icon: "eye.trianglebadge.exclamationmark.fill",
                                color: .red,
                                title: "Masquage strict des apps cachées"
                            )
                        }
                    }
                } header: {
                    Text("Apparence & Écran d'accueil")
                }

                // MARK: 5. Storage, Data & Behavior
                Section {
                    if sharedModel.multiLCStatus != 2 {
                        NavigationLink {
                            LCStorageManagementView()
                        } label: {
                            settingsLabel(
                                icon: "internaldrive.fill",
                                color: .gray,
                                title: "Gestion du stockage"
                            )
                        }
                    }

                    NavigationLink {
                        NotesStorageCleanerView()
                    } label: {
                        settingsLabel(
                            icon: "sparkles",
                            color: .pink,
                            title: "Espace & nettoyage rapide"
                        )
                    }

                    NavigationLink {
                        LCDataManagementView()
                    } label: {
                        settingsLabel(
                            icon: "externaldrive.fill.badge.timemachine",
                            color: .blue,
                            title: "Données & Sauvegardes"
                        )
                    }

                    Button {
                        showOriginalLCSettings = true
                    } label: {
                        settingsLabel(
                            icon: "gearshape.2.fill",
                            color: .gray,
                            title: "Tous les réglages LiveContainer"
                        )
                    }
                    .foregroundColor(.primary)
                    .sheet(isPresented: $showOriginalLCSettings) {
                        LCSettingsView()
                            .environmentObject(sharedModel)
                    }

                    Toggle(isOn: $silentSwitchApp) {
                        settingsLabel(
                            icon: "arrow.left.arrow.right.square.fill",
                            color: .teal,
                            title: "Changement d'app sans confirmation"
                        )
                    }

                    Toggle(isOn: $silentOpenWebPage) {
                        settingsLabel(
                            icon: "safari.fill",
                            color: .blue,
                            title: "Ouverture de liens directe"
                        )
                    }

                    Toggle(isOn: $dontSignApp) {
                        settingsLabel(
                            icon: "nosign",
                            color: .secondary,
                            title: "Ne pas signer automatiquement"
                        )
                    }

                    Button {
                        showWhatsNewSheet = true
                    } label: {
                        settingsLabel(
                            icon: "gift.fill",
                            color: Color(red: 0.98, green: 0.56, blue: 0.06),
                            title: "Nouveautés de Note's \(NotesWhatsNewView.currentFeatureVersion)"
                        )
                    }

                    Button {
                        clearNotifications()
                    } label: {
                        settingsLabel(
                            icon: "bell.slash.fill",
                            color: .red,
                            title: "Effacer les notifications & badges"
                        )
                    }
                } header: {
                    Text("Stockage & Comportement")
                } footer: {
                    VStack(spacing: 6) {
                        Text("Note's v\(NotesWhatsNewView.currentFeatureVersion) • Architecture LiveContainer iOS 26")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                        Text(LCUtils.getVersionInfo())
                            .font(.system(size: 11, design: .monospaced))
                        Text("Crédits : LiveContainer • outils de débogage d'après StikDebug et Husk • StikJIT • VPN local d'après StosVPN (SideStore) • bibliothèque idevice • données de carte © OpenStreetMap contributors")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                    .padding(.bottom, 20)
                    .onTapGesture(count: 5) {
                        sharedModel.developerMode = true
                    }
                }

                if sharedModel.developerMode {
                    Section("Options Développeur") {
                        Toggle("Injecter les tweaks dans l'hôte", isOn: $injectToLCItself)
                        Toggle("Ignorer JIT au lancement", isOn: $ignoreJITOnLaunch)
                        Toggle("Garder l'app sélectionnée en quittant", isOn: $keepSelectedWhenQuit)
                        Toggle("Attendre le débogueur", isOn: $waitForDebugger)
                        Toggle("Partager les données privées avec LiveProcess", isOn: $sharePrivateDataWithLiveProcess)
                        Toggle("Désactiver le watchdog LiveProcess", isOn: $disableLiveProcessWatchdog)
                        Button("Réinitialiser le cache des symboles") {
                            LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
                        }
                    }
                }

                // Icône de l'app au choix
                NotesAppIconPickerSection()

                // Sauvegarde / restauration de toutes les données
                LCDataTransferSection()

                // Tout en bas : soutien Ko-fi + GitHub
                SupportLinksSection()
            }
            .listStyle(.insetGrouped)
            .notesHideScrollBackground()
            .navigationTitle("Réglages")
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(isPresented: $showWhatsNewSheet) {
            NotesWhatsNewView {
                showWhatsNewSheet = false
            }
        }
        .sheet(isPresented: $showExportShareSheet) {
            if let exportShareURL {
                ActivityViewController(activityItems: [exportShareURL])
            }
        }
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
        .onAppear {
            certificateDataFound = (LCSharedUtils.certificatePassword() != nil)
            if !isViewAppeared {
                isViewAppeared = true
                if sharedModel.selectedTab == .settings, let link = sharedModel.deepLink {
                    sharedModel.deepLink = nil
                    handleURL(url: link)
                }
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .settings, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }

    // MARK: - Apple Settings Row & Appearance Helpers

    private func appearanceOptionCard(_ mode: NotesAppearanceMode) -> some View {
        let isSelected = security.appearanceMode == mode
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                security.appearanceMode = mode
            }
        } label: {
            VStack(spacing: 8) {
                // Miniature iOS Screen Preview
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

    private func settingsLabel(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title.loc)
                .font(.system(size: 16))
                .foregroundColor(.primary)
        }
    }

    // MARK: - Certificate & System Logic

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

    /// Exports the signing certificate (stored as a PKCS#12 blob) to
    /// Documents/Export, then opens the share sheet. The message shows the
    /// password needed to re-import the file elsewhere.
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

    func handleURL(url: URL) {
        if url.host == "certificate",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let queryItems = comps.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                  let password = queryItems["password"],
                  let certData = Data(base64Encoded: encodedCert) else { return }
            onSideStoreCertificateCallback(certificateData: certData, password: password)
        }
    }
}

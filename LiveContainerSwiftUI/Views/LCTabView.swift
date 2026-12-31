//
//  LCTabView.swift
//  Note's
//
//  Root Gatekeeper (Optional Passcode + Local Apple Notes Decoy) & Native iOS 26 Apple Liquid Glass Tab Bar
//

import Foundation
import Security
import SwiftUI
import UIKit

struct LCTabView: View {
    @State var errorShow = false
    @State var crashReportShow = false
    @State var errorInfo = ""

    @EnvironmentObject var sharedModel: SharedModel
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @Environment(\.scenePhase) var scenePhase

    @ObservedObject private var security = NotesSecurityManager.shared
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @ObservedObject private var transferApproval = LCLiveTransferApproval.shared
    @StateObject var downloadHelper = DownloadHelper()
    @State var shouldToggleMainWindowOpen = false
    @State private var didRunDiagnosticsAfterUnlock = false
    @State private var showWhatsNew = false

    let pub = NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)

    var body: some View {
        ZStack {
            switch security.gateState {
            case .onboarding:
                PasscodeLockView(mode: .onboardingSetup)
                    .transition(.opacity)

            case .keypadLocked:
                PasscodeLockView(mode: .standardLock)
                    .transition(.opacity)

            case .decoyNotes:
                LocalAppleNotesDecoyView()
                    .transition(.opacity)

            case .unlocked:
                if let lock = parental.globalLock(at: parental.now) {
                    NotesParentalLockScreen(lock: lock)
                        .transition(.opacity)
                } else {
                    unlockedModernShell
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }
            }

            // App-Switcher Multitasking Privacy Blur Overlay
            if (security.showPrivacyBlur || security.isScreenCaptured) && security.gateState == .unlocked {
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .ignoresSafeArea()

                    VStack(spacing: 12) {
                        Image(systemName: "note.text")
                            .font(.system(size: 40, weight: .medium))
                            .foregroundColor(Color(red: 0.96, green: 0.58, blue: 0.08))
                        Text("Note's")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundColor(.primary)
                        if security.isScreenCaptured {
                            Text("Contenu masqué pendant l'enregistrement ou la recopie de l'écran.")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 40)
                        }
                    }
                }
                .transition(.opacity)
                .zIndex(999)
            }
        }
        .preferredColorScheme(security.appearanceMode.swiftUIColorScheme)
        .downloadAlert(helper: downloadHelper)
        .environmentObject(downloadHelper)
        .alert("Erreur", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
            Button("Copier") {
                copyError()
            }
        } message: {
            Text(errorInfo)
        }
        // Import direct depuis une autre Note's signée avec un autre Apple ID :
        // l'accord est demandé ici, une seule fois par instance demandeuse.
        .alert("Autoriser l'import des données ?", isPresented: Binding(get: { transferApproval.pending != nil }, set: { presented in
            if !presented, let pending = transferApproval.pending { transferApproval.deny(pending) }
        }), presenting: transferApproval.pending) { request in
            Button("Refuser", role: .cancel) {
                transferApproval.deny(request)
            }
            Button("Autoriser l'import") {
                transferApproval.approve(request)
            }
        } message: { request in
            Text("\(request.label) demande à copier TOUTES les données de cette instance : apps invitées et leurs données, notes, réglages.\n\nElle est signée avec un autre Apple ID que celui-ci. Code : \(request.code). Autorise seulement si tu viens de lancer l'import dans l'autre instance et que le code \(request.code) y est affiché.")
        }
        .sheet(isPresented: $crashReportShow) {
            NavigationView {
                ScrollView {
                    Text(errorInfo)
                        .font(.system(size: 12, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: false)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if #available(iOS 16.0, *) {
                            if let log = UserDefaults.lcShared().url(forKey: "LC32BitTranslationLayerLogFile") {
                                ShareLink(item: log)
                            } else {
                                ShareLink(item: errorInfo)
                            }
                        } else {
                            Button("Copier") { copyError() }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Fermer") {
                            crashReportShow = false
                        }
                    }
                }
                .navigationTitle("Rapport")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(isPresented: $showWhatsNew) {
            NotesWhatsNewView {
                showWhatsNew = false
            }
        }
        .sheet(item: $parental.pendingAuthRequest) { request in
            NotesParentalAuthorizeSheet(request: request)
        }
        .task {
            security.applyAppearanceToAllWindows()
            closeDuplicatedWindow()
            checkTeamId()
            checkPrivateContainerBookmark()
            parental.start()
            NotesAutoBackupManager.shared.start()
            NotesParentalServerSync.shared.start()
        }
        .onChange(of: security.appearanceMode) { _ in
            security.applyAppearanceToAllWindows()
        }
        .onChange(of: security.gateState) { newState in
            if newState == .unlocked && !didRunDiagnosticsAfterUnlock {
                didRunDiagnosticsAfterUnlock = true
                checkLastLaunchError()
                checkAndSaveBundleId()
                checkGetTaskAllow()
            }
            if newState == .unlocked {
                presentWhatsNewIfNeeded()
            }
        }
        .onChange(of: scenePhase) { newPhase in
            security.handleScenePhase(newPhase)
            parental.handleScenePhase(newPhase)
            NotesAutoBackupManager.shared.handleScenePhase(newPhase)
            NotesParentalServerSync.shared.handleScenePhase(newPhase)
        }
        .onReceive(pub) { out in
            if let scene1 = sceneDelegate.window?.windowScene,
               let scene2 = out.object as? UIWindowScene,
               scene1 == scene2 {
                if shouldToggleMainWindowOpen {
                    DataManager.shared.model.mainWindowOpened = false
                }
            }
        }
        .onOpenURL { url in
            dispatchURL(url: url)
        }
    }

    // MARK: - Native Base Apple iOS 26 Liquid Glass Tab Bar Shell (calcul'ette Parity)

    private var unlockedModernShell: some View {
        NativeAppleLiquidGlassTabShell(
            selectedTab: $sharedModel.selectedTab,
            isSecondaryLC: DataManager.shared.model.multiLCStatus == 2,
            sharedModel: sharedModel,
            sortManager: LCAppSortManager.shared,
            downloadHelper: downloadHelper,
            sceneDelegate: sceneDelegate
        )
        .ignoresSafeArea()
        .onAppear {
            security.applyAppearanceToAllWindows()
            if !didRunDiagnosticsAfterUnlock {
                didRunDiagnosticsAfterUnlock = true
                checkLastLaunchError()
                checkAndSaveBundleId()
                checkGetTaskAllow()
            }
            presentWhatsNewIfNeeded()
        }
    }

    private func presentWhatsNewIfNeeded() {
        guard NotesWhatsNewView.shouldPresent else { return }
        NotesWhatsNewView.markPresented()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if !crashReportShow && !errorShow {
                showWhatsNew = true
            }
        }
    }

    // MARK: - LiveContainer Core Lifecycle & Deep Links

    func dispatchURL(url: URL) {
        // Certificate callback from SideStore/AltStore can also be stored immediately even if locked
        if url.host?.lowercased() == "certificate",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let queryItems = comps.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            if let encodedCert = queryItems["cert"]?.removingPercentEncoding,
               let password = queryItems["password"],
               let certData = Data(base64Encoded: encodedCert) {
                LCSharedUtils.storeCertificate(data: certData, password: password)
            }
        }

        // Pairing hand-offs (SideStore callback or "Ouvrir dans Note's" with a pairing file)
        // must be consumed before the IPA/APK file-import path.
        if PairingFileStore.handleIncomingURL(url) {
            sharedModel.selectedTab = .tools
            return
        }

        repeat {
            if url.isFileURL {
                sharedModel.selectedTab = .apps
                break
            }
            if url.scheme?.lowercased() == "sidestore" {
                sharedModel.selectedTab = .apps
                break
            }
            guard let host = url.host?.lowercased() else {
                return
            }
            switch host {
            case "livecontainer-launch", "install", "open-web-page", "open-url":
                sharedModel.selectedTab = .apps
            case "certificate":
                sharedModel.selectedTab = .settings
            case "source":
                sharedModel.selectedTab = .sources
            default:
                return
            }
        } while false

        sharedModel.deepLink = url
    }

    func closeDuplicatedWindow() {
        if let session = sceneDelegate.window?.windowScene?.session, DataManager.shared.model.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { e in
                print(e)
            }
        } else {
            shouldToggleMainWindowOpen = true
        }
        DataManager.shared.model.mainWindowOpened = true
    }

    func checkLastLaunchError() {
        var errorStr = UserDefaults.standard.string(forKey: "error")
        if errorStr == nil && UserDefaults.standard.bool(forKey: "SigningInProgress") {
            errorStr = "lc.signer.crashDuringSignErr".loc
            UserDefaults.standard.removeObject(forKey: "SigningInProgress")
        }
        guard let errorStr else { return }
        UserDefaults.standard.removeObject(forKey: "error")
        errorInfo = errorStr
        crashReportShow = true
    }

    func copyError() {
        UIPasteboard.general.string = errorInfo
    }

    func checkTeamId() {
        if let certificateTeamId = UserDefaults.standard.string(forKey: "LCCertificateTeamId") {
            if DataManager.shared.model.multiLCStatus != 2 { return }
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else { return }
            if certificateTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
            }
            return
        }
        guard let currentTeamId = LCSharedUtils.teamIdentifier() else { return }
        if DataManager.shared.model.multiLCStatus == 2 {
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else { return }
            if currentTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
        }
        UserDefaults.standard.set(currentTeamId, forKey: "LCCertificateTeamId")
    }

    func checkAndSaveBundleId() {
        if DataManager.shared.model.multiLCStatus == 2 {
            let scheme = UserDefaults.lcAppUrlScheme() ?? ""
            LCUtils.appGroupUserDefault.set(Bundle.main.bundleIdentifier, forKey: "LCBundleID.\(scheme)")
        }
        if UserDefaults.standard.bool(forKey: "LCBundleIdChecked") { return }

        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "application-identifier" as CFString, nil),
              let appIdentifier = value.takeRetainedValue() as? String,
              let bundleId = Bundle.main.bundleIdentifier else {
            return
        }

        var correctBundleId = ""
        if appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
        }
        if bundleId != correctBundleId {
            errorInfo = "lc.settings.bundleIdMismatch %@ %@".localizeWithFormat(bundleId, correctBundleId)
            errorShow = true
        }
        UserDefaults.standard.set(true, forKey: "LCBundleIdChecked")
    }

    func checkGetTaskAllow() {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "get-task-allow" as CFString, nil),
              (value.takeRetainedValue() as? NSNumber)?.boolValue ?? false else {
            errorInfo = "lc.settings.notDevCert".loc
            errorShow = true
            return
        }
    }

    func checkPrivateContainerBookmark() {
        if sharedModel.multiLCStatus == 2 { return }
        if LCUtils.appGroupUserDefault.object(forKey: "LCLaunchExtensionPrivateDocBookmark") != nil { return }
        guard let bookmark = LCUtils.bookmark(for: LCPath.docPath) else { return }
        LCUtils.appGroupUserDefault.set(bookmark, forKey: "LCLaunchExtensionPrivateDocBookmark")
    }
}

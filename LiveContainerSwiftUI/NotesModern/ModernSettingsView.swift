//
//  ModernSettingsView.swift
//  Note's
//
//  Onglet Réglages façon app Réglages d'iOS : une page d'accueil avec des
//  groupes de lignes (icône, titre, valeur, chevron) et quatre sous-menus qui
//  rassemblent tout ce qui va ensemble :
//  - Apparence & interface (thème, fond d'écran, icônes, écran d'accueil, langue)
//  - Sécurité & contrôle parental (code secret, confidentialité, contrôle parental)
//  - Apps & exécution (JIT, multitâche, signature, débogage/Android, comportement)
//  - Sauvegarde, serveur & stockage (sauvegarde auto, synchro serveur/partagée,
//    stockage et nettoyage)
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
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @ObservedObject private var sync = NotesAutoBackupManager.shared

    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .StikJIT

    @State private var certificateDataFound = false
    @State private var isViewAppeared = false
    @State private var showWhatsNewSheet = false
    @State private var successShow = false
    @State private var successInfo = ""
    @State private var errorShow = false
    @State private var errorInfo = ""

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()

                List {
                    heroSection

                    Section {
                        NavigationLink {
                            NotesAppearanceSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "paintbrush.fill",
                                color: .indigo,
                                title: "Apparence & interface",
                                value: security.appearanceMode.title.loc
                            )
                        }
                    } header: {
                        Text("Personnalisation")
                    } footer: {
                        Text("Tout ce qui change l'allure de Note's : thème, fond d'écran, icônes, écran d'accueil et langue.")
                    }

                    Section {
                        NavigationLink {
                            NotesSecuritySettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "lock.shield.fill",
                                color: .red,
                                title: "Sécurité & contrôle parental",
                                value: securityValue
                            )
                        }
                    } header: {
                        Text("Protection")
                    } footer: {
                        Text("Code secret, confidentialité, leurre Notes et contrôle parental (temps d'écran, apps bloquées, plages horaires).")
                    }

                    Section {
                        NavigationLink {
                            NotesAppsSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "square.stack.3d.up.fill",
                                color: .teal,
                                title: "Apps & exécution",
                                value: jitEnabler.displayName
                            )
                        }
                    } header: {
                        Text("Apps")
                    } footer: {
                        Text("Exécution et multitâche, signature JIT-Less, débogage, Android et comportement des apps.")
                    }

                    Section {
                        NavigationLink {
                            NotesBackupSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "externaldrive.fill.badge.timemachine",
                                color: .blue,
                                title: "Sauvegarde, serveur & stockage",
                                value: backupValue
                            )
                        }

                        Button {
                            showWhatsNewSheet = true
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "gift.fill",
                                color: Color(red: 0.98, green: 0.56, blue: 0.06),
                                title: "Nouveautés de Note's \(NotesVersion.short)"
                            )
                        }
                        .foregroundColor(.primary)
                    } header: {
                        Text("Données & mises à jour")
                    } footer: {
                        Text("Sauvegarde automatique, synchronisation serveur et partagée, stockage et nettoyage, nouveautés de la version.")
                    }

                    // Tout en bas : soutien Ko-fi + GitHub
                    SupportLinksSection()

                    // Version de Note's : TOUJOURS tout en bas des réglages (jamais au milieu).
                    NotesVersionFooterSection {
                        sharedModel.developerMode = true
                    }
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

    // MARK: - Bannière d'en-tête

    private var heroSection: some View {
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
                        Text(NotesVersion.short)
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
    }

    // MARK: - Valeurs affichées dans les lignes

    private var parentalValue: String {
        guard parental.isEnabledAndProtected else { return "Désactivé" }
        if parental.temporaryUnlockRemaining > 0 { return "Déverrouillé" }
        if parental.pauseRemaining > 0 { return "En pause" }
        if parental.state.pendingRequest != nil { return "Demande en attente" }
        return "Actif"
    }

    private var securityValue: String {
        let code = security.isPasscodeEnabled ? "Code \(security.passcodeLength) chiffres" : "Sans code"
        if parental.isEnabledAndProtected { return "\(code) · Parental \(parentalValue.lowercased())" }
        return code
    }

    private var backupValue: String {
        if sync.isServerConfigured {
            if sync.serverState == .notAuthorized { return "Serveur : code refusé" }
            if sync.serverState == .unreachable { return "Serveur non connecté" }
            if sync.serverState == .checking { return "Serveur : vérification…" }
            if sync.serverIsSyncing { return "Serveur : envoi…" }
        }
        if !sync.isEnabled { return "Désactivée" }
        if sync.isSyncing { return "Synchronisation…" }
        if sync.pendingChanges { return "En attente" }
        if let date = sync.lastSyncDate {
            let f = DateFormatter()
            f.locale = Locale(identifier: "fr_FR")
            f.timeStyle = .short
            f.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
            return f.string(from: date)
        }
        return "Automatique"
    }

    // MARK: - Lien profond (callback certificat SideStore / AltStore)

    func handleURL(url: URL) {
        if url.host == "certificate",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let queryItems = comps.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                  let password = queryItems["password"],
                  let certData = Data(base64Encoded: encodedCert) else { return }
            LCSharedUtils.storeCertificate(data: certData, password: password)
            certificateDataFound = true
            successInfo = "Certificat importé avec succès."
            successShow = true
        }
    }
}

//
//  ModernTweaksView.swift
//  Note's
//
//  Apple-Style Tweak & Dynamic Library Injection Manager
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ModernTweaksView: View {
    var body: some View {
        NavigationView {
            ModernTweakFolderScreen(baseUrl: LCPath.tweakPath, isRoot: true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

struct ModernTweakFolderScreen: View {
    let baseUrl: URL
    let isRoot: Bool

    @EnvironmentObject private var sharedModel: SharedModel
    @State private var tweakItems: [LCTweakItem] = []
    @State private var choosingTweak = false
    @State private var isTweakSigning = false
    @State private var errorShow = false
    @State private var errorInfo = ""

    @StateObject private var folderNameInput = InputHelper()
    @StateObject private var renameInput = InputHelper()

    private var activeCount: Int {
        tweakItems.filter { $0.isEnabled && !$0.isFolder && $0.displayName != "TweakLoader.dylib" }.count
    }

    private var profileFoldersCount: Int {
        tweakItems.filter { $0.isFolder && !$0.isFramework }.count
    }

    var body: some View {
        ZStack {
            NotesAmbientWallpaper()

            List {
                if isRoot {
                    Section {
                        VStack(spacing: 12) {
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [
                                                    Color(red: 0.62, green: 0.32, blue: 0.96),
                                                    Color(red: 0.96, green: 0.48, blue: 0.12)
                                                ],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 46, height: 46)
                                    Image(systemName: "cpu.fill")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundColor(.white)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Moteur CydiaSubstrate / ElleKit")
                                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                                    Text("Injection dynamique .dylib, .deb & .framework")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                            HStack(spacing: 12) {
                                tweakStatPill(
                                    icon: "puzzlepiece.extension.fill",
                                    color: .purple,
                                    value: "\(activeCount)",
                                    label: "Tweaks globaux actifs"
                                )
                                tweakStatPill(
                                    icon: "folder.fill",
                                    color: .orange,
                                    value: "\(profileFoldersCount)",
                                    label: "Profils par app"
                                )
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    }
                }

                Section {
                    if tweakItems.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 32, weight: .light))
                                .foregroundColor(.secondary.opacity(0.6))
                            Text(isRoot ? "Aucun tweak installé" : "Ce dossier de profil est vide")
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Text("Importez un fichier .dylib, .framework ou .deb via le bouton + en haut à droite.")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary.opacity(0.8))
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    } else {
                        ForEach(tweakItems, id: \.self) { item in
                            tweakRow(for: item)
                        }
                        .onDelete(perform: deleteOffsets)
                    }
                } header: {
                    Text(isRoot ? "Bibliothèques & Profils" : "Contenu du profil")
                } footer: {
                    Text(
                        isRoot
                            ? "Les bibliothèques placées à la racine sont injectées globalement. Créez un dossier pour isoler des tweaks dédiés à une application spécifique."
                            : "Sélectionnez ce dossier dans les réglages d'une application pour lui injecter uniquement ces tweaks."
                    )
                    .padding(.bottom, 16)
                }
            }
            .listStyle(.insetGrouped)
            .notesHideScrollBackground()
        }
        .navigationTitle(isRoot ? "Tweaks" : baseUrl.lastPathComponent)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !isTweakSigning && LCSharedUtils.certificatePassword() != nil {
                    Button {
                        Task { await signAllTweaks() }
                    } label: {
                        Label("Signer", systemImage: "signature")
                            .font(.system(size: 15, weight: .semibold))
                    }
                } else if isTweakSigning {
                    ProgressView()
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        choosingTweak = true
                    } label: {
                        Label("Importer .dylib / .framework / .deb", systemImage: "square.and.arrow.down")
                    }

                    if isRoot {
                        Button {
                            Task { await createNewFolder() }
                        } label: {
                            Label("Nouveau dossier de profil", systemImage: "folder.badge.plus")
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.62, blue: 0.10),
                                    Color(red: 0.95, green: 0.44, blue: 0.02)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
        }
        .onAppear {
            reloadItems()
        }
        .betterFileImporter(
            isPresented: $choosingTweak,
            types: [.dylib, .lcFramework, .deb],
            multiple: true,
            callback: { urls in
                Task { await importTweaks(urls) }
            },
            onDismiss: { choosingTweak = false }
        )
        .textFieldAlert(
            isPresented: $folderNameInput.show,
            title: "Nouveau profil de Tweaks",
            text: $folderNameInput.initVal,
            placeholder: "Ex: YouTubeTweaks",
            action: { folderNameInput.close(result: $0) },
            actionCancel: { _ in folderNameInput.close(result: nil) }
        )
        .textFieldAlert(
            isPresented: $renameInput.show,
            title: "Renommer",
            text: $renameInput.initVal,
            placeholder: "",
            action: { renameInput.close(result: $0) },
            actionCancel: { _ in renameInput.close(result: nil) }
        )
        .alert("Erreur Tweaks", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorInfo.loc)
        }
    }

    // MARK: - Row & Cards

    private func tweakStatPill(icon: String, color: Color, value: String, label: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                Text(label.loc)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func tweakRow(for item: LCTweakItem) -> some View {
        let badgeInfo: (icon: String, color: Color, subtitle: String) = {
            if item.isFolder && !item.isFramework {
                return ("folder.fill", .orange, "Profil dédié par application")
            } else if item.isFramework {
                return ("shippingbox.fill", .blue, "Framework dynamique")
            } else if item.isTweak {
                return ("puzzlepiece.extension.fill", .purple, item.displayName == "TweakLoader.dylib" ? "Chargeur système intégré" : "Bibliothèque dynamique (.dylib)")
            } else {
                return ("doc.fill", .gray, "Fichier auxiliaire")
            }
        }()

        HStack(spacing: 12) {
            if item.isFolder && !item.isFramework {
                NavigationLink {
                    ModernTweakFolderScreen(baseUrl: item.fileUrl, isRoot: false)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: badgeInfo.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 32)
                            .background(badgeInfo.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayName)
                                .font(.system(size: 15.5, weight: .semibold))
                            Text(badgeInfo.subtitle)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    .opacity(item.isEnabled ? 1.0 : 0.45)
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: badgeInfo.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(badgeInfo.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayName)
                            .font(.system(size: 15.5, weight: .medium))
                            .lineLimit(1)
                        Text(badgeInfo.subtitle)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .opacity(item.isEnabled ? 1.0 : 0.45)

                if item.displayName != "TweakLoader.dylib" {
                    Toggle("", isOn: Binding(
                        get: { item.isEnabled },
                        set: { setEnabled(item: item, enabled: $0) }
                    ))
                    .labelsHidden()
                    .tint(Color(red: 0.96, green: 0.54, blue: 0.04))
                }
            }
        }
        .contextMenu {
            if item.displayName != "TweakLoader.dylib" {
                Button {
                    Task { await renameItem(item) }
                } label: {
                    Label("Renommer", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    deleteSingle(item)
                } label: {
                    Label("Supprimer", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - File Operations

    private func reloadItems() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: baseUrl.path) {
            try? fm.createDirectory(at: baseUrl, withIntermediateDirectories: true)
        }
        do {
            let names = try fm.contentsOfDirectory(atPath: baseUrl.path).sorted()
            var loaded: [LCTweakItem] = []
            for fileName in names where !fileName.hasPrefix(".") {
                let fileUrl = baseUrl.appendingPathComponent(fileName)
                var isDir: ObjCBool = false
                fm.fileExists(atPath: fileUrl.path, isDirectory: &isDir)
                let isEnabled = !fileName.hasSuffix(LCTweakItem.disabledSuffix)
                let baseName = isEnabled ? fileName : String(fileName.dropLast(LCTweakItem.disabledSuffix.count))
                let isFramework = isDir.boolValue && baseName.hasSuffix(".framework")
                let isTweak = !isDir.boolValue && baseName.hasSuffix(".dylib")
                loaded.append(
                    LCTweakItem(
                        fileUrl: fileUrl,
                        isFolder: isDir.boolValue,
                        isFramework: isFramework,
                        isTweak: isTweak,
                        isEnabled: isEnabled
                    )
                )
            }
            self.tweakItems = loaded
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func setEnabled(item: LCTweakItem, enabled: Bool) {
        guard item.isEnabled != enabled else { return }
        let newName = enabled ? item.displayName : item.displayName + LCTweakItem.disabledSuffix
        let dest = baseUrl.appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: item.fileUrl, to: dest)
            reloadItems()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func deleteOffsets(_ offsets: IndexSet) {
        for idx in offsets {
            let item = tweakItems[idx]
            guard item.displayName != "TweakLoader.dylib" else { continue }
            deleteSingle(item)
        }
    }

    private func deleteSingle(_ item: LCTweakItem) {
        do {
            try FileManager.default.removeItem(at: item.fileUrl)
            if isRoot && item.isFolder {
                sharedModel.tweakFolderNames.removeAll { $0 == item.displayName }
            }
            reloadItems()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func renameItem(_ item: LCTweakItem) async {
        guard let newName = await renameInput.open(initVal: item.displayName),
              !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let finalFile = item.isEnabled ? newName : newName + LCTweakItem.disabledSuffix
        let dest = baseUrl.appendingPathComponent(finalFile)
        do {
            try FileManager.default.moveItem(at: item.fileUrl, to: dest)
            if isRoot, let idx = sharedModel.tweakFolderNames.firstIndex(of: item.displayName) {
                sharedModel.tweakFolderNames[idx] = newName
            }
            reloadItems()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func createNewFolder() async {
        guard let name = await folderNameInput.open(),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let dest = baseUrl.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
            if isRoot && !sharedModel.tweakFolderNames.contains(name) {
                sharedModel.tweakFolderNames.append(name)
            }
            reloadItems()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func signAllTweaks() async {
        do {
            defer { isTweakSigning = false }
            try await LCUtils.signTweaks(tweakFolderUrl: baseUrl, force: true) { _ in
                isTweakSigning = true
            }
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func importTweaks(_ urls: [URL]) async {
        let fm = FileManager.default
        do {
            for fileUrl in urls {
                guard fileUrl.isFileURL else { continue }
                let ext = fileUrl.pathExtension.lowercased()

                if ext == "deb" {
                    // Extract Debian archive and pull any .dylib / .framework inside
                    let tempDir = fm.temporaryDirectory.appendingPathComponent("deb_\(UUID().uuidString)")
                    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: tempDir) }

                    let p1 = Progress.discreteProgress(totalUnitCount: 100)
                    if extract(fileUrl.path, tempDir.path, p1) == 0 {
                        // Find data.tar.* inside tempDir if ar archive extracted it
                        let topFiles = (try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)) ?? []
                        for tf in topFiles where tf.lastPathComponent.hasPrefix("data.tar") {
                            let dataOut = tempDir.appendingPathComponent("data_payload")
                            try? fm.createDirectory(at: dataOut, withIntermediateDirectories: true)
                            let p2 = Progress.discreteProgress(totalUnitCount: 100)
                            _ = extract(tf.path, dataOut.path, p2)
                        }
                        if let enumerator = fm.enumerator(at: tempDir, includingPropertiesForKeys: nil) {
                            while let subURL = enumerator.nextObject() as? URL {
                                if subURL.pathExtension.lowercased() == "dylib" || subURL.pathExtension.lowercased() == "framework" {
                                    let dest = baseUrl.appendingPathComponent(subURL.lastPathComponent)
                                    if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
                                    try fm.moveItem(at: subURL, to: dest)
                                    patchMachO(at: dest)
                                    if subURL.pathExtension.lowercased() == "framework" {
                                        enumerator.skipDescendants()
                                    }
                                }
                            }
                        }
                    }
                    try? fm.removeItem(at: fileUrl)
                } else {
                    let dest = baseUrl.appendingPathComponent(fileUrl.lastPathComponent)
                    if fm.fileExists(atPath: dest.path) {
                        try fm.removeItem(at: dest)
                    }
                    try fm.moveItem(at: fileUrl, to: dest)
                    patchMachO(at: dest)
                }
            }
            await MainActor.run {
                reloadItems()
            }
        } catch {
            await MainActor.run {
                errorInfo = error.localizedDescription
                errorShow = true
            }
        }
    }

    private func patchMachO(at url: URL) {
        LCParseMachO((url.path as NSString).utf8String, false) { path, header, _, _ in
            LCPatchAddRPath(path, header)
        }
    }
}

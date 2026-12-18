//
//  LocalAppleNotesDecoyView.swift
//  Note's
//
//  Redesigned iOS 26 Apple Notes Decoy Experience (100% Local on iPhone — Zero iCloud)
//  Features: Smart Bento Tiles, Custom Folder Icons, List & Gallery Paper Views,
//            Ruled/Grid Paper Textures, Interactive Checklists & Stealth Secret Unlock.
//

import SwiftUI
import UIKit

enum LocalNotesFilterScope: Hashable {
    case allNotes
    case pinnedOnly
    case checklistsOnly
    case todayOnly
    case folder(UUID)
    case recentlyDeleted
}

struct LocalAppleNotesDecoyView: View {
    @ObservedObject var store = LocalNotesStore.shared
    @ObservedObject var security = NotesSecurityManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedScope: LocalNotesFilterScope? = nil
    @State private var showingNewFolderSheet = false
    @State private var activeEditorNoteID: UUID? = nil
    @State private var showingEditorSheet = false
    @State private var showingUnlockKeypadSheet = false

    private var notesTint: Color {
        colorScheme == .dark
            ? Color(red: 1.0, green: 0.80, blue: 0.12)
            : Color(red: 0.90, green: 0.58, blue: 0.0)
    }

    var body: some View {
        NavigationView {
            LocalNotesFoldersHomeView(
                selectedScope: $selectedScope,
                showingNewFolderSheet: $showingNewFolderSheet,
                notesTint: notesTint,
                onCreateQuickNote: {
                    let created = store.createNote(in: LocalNoteFolder.defaultNotesFolderID)
                    activeEditorNoteID = created.id
                    showingEditorSheet = true
                },
                onSecretHeaderHold: {
                    guard security.hasPasscodeConfigured else {
                        security.unlockFromDecoy()
                        return
                    }
                    let impact = UIImpactFeedbackGenerator(style: .rigid)
                    impact.impactOccurred()
                    showingUnlockKeypadSheet = true
                }
            )
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .tint(notesTint)
        .accentColor(notesTint)
        .sheet(isPresented: $showingNewFolderSheet) {
            NewLocalFolderSheet(notesTint: notesTint)
        }
        .sheet(isPresented: $showingEditorSheet, onDismiss: {
            if let noteID = activeEditorNoteID {
                store.removeIfEmpty(id: noteID)
                activeEditorNoteID = nil
            }
        }) {
            if let noteID = activeEditorNoteID {
                NavigationView {
                    LocalNoteEditorView(
                        noteID: noteID,
                        notesTint: notesTint,
                        onDismissEditor: { showingEditorSheet = false }
                    )
                }
                .tint(notesTint)
                .accentColor(notesTint)
            }
        }
        .fullScreenCover(isPresented: $showingUnlockKeypadSheet) {
            ZStack(alignment: .topTrailing) {
                PasscodeLockView(mode: .unlockFromDecoy {
                    showingUnlockKeypadSheet = false
                })
                Button {
                    showingUnlockKeypadSheet = false
                } label: {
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
    }
}

// MARK: - Redesigned iOS 26 Folders Home ("Dossiers")

private struct LocalNotesFoldersHomeView: View {
    @ObservedObject var store = LocalNotesStore.shared
    @ObservedObject var security = NotesSecurityManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @Binding var selectedScope: LocalNotesFilterScope?
    @Binding var showingNewFolderSheet: Bool
    let notesTint: Color
    var onCreateQuickNote: () -> Void
    var onSecretHeaderHold: () -> Void

    @State private var folderSearchText = ""

    // Adaptive: 2 columns on every iPhone (SE included), more on iPad.
    private let bentoColumns = [
        GridItem(.adaptive(minimum: 128, maximum: 320), spacing: 12)
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(UIColor.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    // Hidden Programmatic NavigationLinks for Smart Tiles & Folders
                    hiddenScopeLinks

                    // 2x2 iOS 26 Smart Notes Bento Grid
                    LazyVGrid(columns: bentoColumns, spacing: 12) {
                        smartBentoTile(
                            title: "Toutes",
                            count: store.activeNotesCount,
                            icon: "tray.full.fill",
                            color: Color(red: 0.95, green: 0.63, blue: 0.05)
                        ) {
                            selectedScope = .allNotes
                        }

                        smartBentoTile(
                            title: "Épinglées",
                            count: store.pinnedNotesCount,
                            icon: "pin.fill",
                            color: Color(red: 0.96, green: 0.44, blue: 0.12)
                        ) {
                            selectedScope = .pinnedOnly
                        }

                        smartBentoTile(
                            title: "Listes",
                            count: store.checklistNotesCount,
                            icon: "checklist",
                            color: Color(red: 0.18, green: 0.72, blue: 0.42)
                        ) {
                            selectedScope = .checklistsOnly
                        }

                        smartBentoTile(
                            title: "Aujourd'hui",
                            count: store.todayNotesCount,
                            icon: "sun.max.fill",
                            color: Color(red: 0.20, green: 0.56, blue: 0.98)
                        ) {
                            selectedScope = .todayOnly
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)

                    // "Sur mon iPhone" Local Folders Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Sur mon iPhone")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundColor(.primary)
                                .onLongPressGesture(minimumDuration: 1.0) {
                                    onSecretHeaderHold()
                                }
                            Spacer()
                            Text("Local")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(notesTint)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(notesTint.opacity(0.14), in: Capsule())
                        }
                        .padding(.horizontal, 22)

                        VStack(spacing: 0) {
                            folderCardRow(
                                icon: "folder.fill",
                                iconColor: notesTint,
                                title: "Toutes sur mon iPhone",
                                count: store.activeNotesCount
                            ) {
                                selectedScope = .allNotes
                            }

                            ForEach(Array(store.folders.enumerated()), id: \.element.id) { idx, folder in
                                Divider().padding(.leading, 56)
                                folderCardRow(
                                    icon: folder.systemImage,
                                    iconColor: notesTint,
                                    title: folder.name,
                                    count: store.countForFolder(folder.id)
                                ) {
                                    selectedScope = .folder(folder.id)
                                }
                                .contextMenu {
                                    if folder.id != LocalNoteFolder.defaultNotesFolderID {
                                        Button(role: .destructive) {
                                            store.deleteFolder(folder)
                                        } label: {
                                            Label("Supprimer le dossier", systemImage: "trash")
                                        }
                                    }
                                }
                            }

                            if store.deletedNotesCount > 0 {
                                Divider().padding(.leading, 56)
                                folderCardRow(
                                    icon: "trash.fill",
                                    iconColor: .secondary,
                                    title: "Supprimées récemment",
                                    count: store.deletedNotesCount
                                ) {
                                    selectedScope = .recentlyDeleted
                                }
                            }
                        }
                        .background(
                            Color(UIColor.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                        )
                        .padding(.horizontal, 18)

                        Text("Vos notes sont stockées à 100 % en local sur cet iPhone, sans iCloud.")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary.opacity(0.75))
                            .padding(.horizontal, 24)
                    }
                }
                .padding(.bottom, 105)
            }

            // Floating iOS 26 Glass Bottom Compose Pill
            HStack {
                Button {
                    showingNewFolderSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 17, weight: .semibold))
                        Text("Dossier")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(notesTint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                }

                Spacer()

                Text("\(store.activeNotesCount) note\(store.activeNotesCount > 1 ? "s" : "")")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .onLongPressGesture(minimumDuration: 1.0) {
                        onSecretHeaderHold()
                    }

                Spacer()

                Button(action: onCreateQuickNote) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.72, blue: 0.12),
                                    Color(red: 0.94, green: 0.54, blue: 0.02)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Circle()
                        )
                        .shadow(color: Color.orange.opacity(0.35), radius: 8, x: 0, y: 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(
                LinearGradient(
                    colors: [
                        Color(UIColor.systemGroupedBackground).opacity(0.0),
                        Color(UIColor.systemGroupedBackground).opacity(0.92)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .navigationTitle("Dossiers")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !security.hasPasscodeConfigured {
                    Button {
                        security.unlockFromDecoy()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .bold))
                            Text("Note's")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                    }
                }
            }
        }
        .searchable(text: $folderSearchText, prompt: "Rechercher dans vos notes")
        .onChange(of: folderSearchText) { newValue in
            if security.checkSecretUnlockFromNotesSearch(newValue) {
                folderSearchText = ""
            }
        }
    }

    @ViewBuilder
    private var hiddenScopeLinks: some View {
        Group {
            NavigationLink(
                tag: LocalNotesFilterScope.allNotes,
                selection: $selectedScope,
                destination: { LocalNotesCollectionView(scope: .allNotes, title: "Toutes les notes", notesTint: notesTint, onSecretHeaderHold: onSecretHeaderHold) },
                label: { EmptyView() }
            )
            NavigationLink(
                tag: LocalNotesFilterScope.pinnedOnly,
                selection: $selectedScope,
                destination: { LocalNotesCollectionView(scope: .pinnedOnly, title: "Épinglées", notesTint: notesTint, onSecretHeaderHold: onSecretHeaderHold) },
                label: { EmptyView() }
            )
            NavigationLink(
                tag: LocalNotesFilterScope.checklistsOnly,
                selection: $selectedScope,
                destination: { LocalNotesCollectionView(scope: .checklistsOnly, title: "Listes à cocher", notesTint: notesTint, onSecretHeaderHold: onSecretHeaderHold) },
                label: { EmptyView() }
            )
            NavigationLink(
                tag: LocalNotesFilterScope.todayOnly,
                selection: $selectedScope,
                destination: { LocalNotesCollectionView(scope: .todayOnly, title: "Aujourd'hui", notesTint: notesTint, onSecretHeaderHold: onSecretHeaderHold) },
                label: { EmptyView() }
            )
            NavigationLink(
                tag: LocalNotesFilterScope.recentlyDeleted,
                selection: $selectedScope,
                destination: { LocalNotesCollectionView(scope: .recentlyDeleted, title: "Supprimées récemment", notesTint: notesTint, onSecretHeaderHold: onSecretHeaderHold) },
                label: { EmptyView() }
            )
            ForEach(store.folders) { folder in
                NavigationLink(
                    tag: LocalNotesFilterScope.folder(folder.id),
                    selection: $selectedScope,
                    destination: { LocalNotesCollectionView(scope: .folder(folder.id), title: folder.name, notesTint: notesTint, onSecretHeaderHold: onSecretHeaderHold) },
                    label: { EmptyView() }
                )
            }
        }
        .hidden()
        .frame(height: 0)
    }

    private func smartBentoTile(title: String, count: Int, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ZStack {
                        Circle()
                            .fill(color)
                            .frame(width: 34, height: 34)
                        Image(systemName: icon)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                    }
                    Spacer()
                    Text("\(count)")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                }

                Text(title.loc)
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.secondary)
            }
            .padding(14)
            .background(
                Color(UIColor.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private func folderCardRow(icon: String, iconColor: Color, title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(iconColor)
                    .frame(width: 28, height: 28)
                    .background(iconColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(title.loc)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundColor(.primary)

                Spacer()

                Text("\(count)")
                    .font(.system(size: 15.5, weight: .regular, design: .rounded))
                    .foregroundColor(.secondary)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - New Folder Sheet with Custom Icon Picker

private struct NewLocalFolderSheet: View {
    @ObservedObject var store = LocalNotesStore.shared
    let notesTint: Color
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var selectedIcon = "folder.fill"

    private let icons = [
        "folder.fill", "lightbulb.fill", "bookmark.fill", "cart.fill",
        "briefcase.fill", "star.fill", "heart.fill", "graduationcap.fill",
        "house.fill", "airplane", "music.note", "lock.doc.fill"
    ]

    var body: some View {
        NavigationView {
            Form {
                Section("Nom du dossier") {
                    TextField("Ex: Projets personnels", text: $name)
                }

                Section("Icône") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                        ForEach(icons, id: \.self) { ic in
                            Button {
                                selectedIcon = ic
                            } label: {
                                Image(systemName: ic)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(selectedIcon == ic ? .white : notesTint)
                                    .frame(width: 42, height: 42)
                                    .background(
                                        selectedIcon == ic ? notesTint : notesTint.opacity(0.12),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle("Nouveau dossier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Créer") {
                        store.addFolder(name: name, icon: selectedIcon)
                        dismiss()
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .tint(notesTint)
    }
}

// MARK: - Notes Collection (List View + Gallery Paper Cards View)

private struct LocalNotesCollectionView: View {
    @ObservedObject var store = LocalNotesStore.shared
    @ObservedObject var security = NotesSecurityManager.shared

    let scope: LocalNotesFilterScope
    let title: String
    let notesTint: Color
    var onSecretHeaderHold: () -> Void

    @AppStorage("LocalNotesGalleryMode") private var isGalleryMode = false
    @State private var searchText: String = ""
    @State private var selectedNoteIDForPush: UUID? = nil
    @State private var moveTargetNoteID: UUID? = nil
    @State private var showMoveFolderDialog = false

    // Adaptive gallery: 2 columns on iPhone, 3–6 on iPad depending on the width.
    private let galleryColumns = [
        GridItem(.adaptive(minimum: 132, maximum: 280), spacing: 14)
    ]

    private var filteredNotes: [LocalNoteItem] {
        let base: [LocalNoteItem]
        switch scope {
        case .allNotes:
            base = store.notes.filter { !$0.isDeleted }
        case .pinnedOnly:
            base = store.notes.filter { !$0.isDeleted && $0.isPinned }
        case .checklistsOnly:
            base = store.notes.filter { !$0.isDeleted && $0.hasChecklists }
        case .todayOnly:
            base = store.notes.filter { !$0.isDeleted && Calendar.current.isDateInToday($0.updatedAt) }
        case .folder(let fid):
            base = store.notes.filter { !$0.isDeleted && $0.folderID == fid }
        case .recentlyDeleted:
            base = store.notes.filter { $0.isDeleted }
        }

        let sorted = base.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
            return $0.updatedAt > $1.updatedAt
        }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter { $0.combinedSearchableText.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(UIColor.systemGroupedBackground)
                .ignoresSafeArea()

            if filteredNotes.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(notesTint.opacity(0.12))
                            .frame(width: 72, height: 72)
                        Image(systemName: scope == .recentlyDeleted ? "trash" : "note.text")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundColor(notesTint)
                    }
                    Text(scope == .recentlyDeleted ? "Corbeille vide" : "Aucune note ici")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                    if scope != .recentlyDeleted {
                        Text("Touchez le bouton crayon en bas à droite pour créer une note locale.")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 42)
                    }
                    Spacer()
                }
            } else if isGalleryMode {
                // Gallery Miniature Paper Cards View
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: galleryColumns, spacing: 18) {
                        ForEach(filteredNotes) { note in
                            NavigationLink {
                                LocalNoteEditorView(noteID: note.id, notesTint: notesTint, onDismissEditor: {})
                            } label: {
                                galleryPaperCard(for: note)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                noteContextMenu(for: note)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 100)
                }
            } else {
                // Classic Refined Apple Notes Inset List View
                List {
                    let pinned = (scope == .recentlyDeleted || scope == .pinnedOnly) ? [] : filteredNotes.filter { $0.isPinned }
                    let unpinned = (scope == .recentlyDeleted || scope == .pinnedOnly) ? filteredNotes : filteredNotes.filter { !$0.isPinned }

                    if !pinned.isEmpty {
                        Section {
                            ForEach(pinned) { note in
                                listNoteRow(for: note)
                            }
                        } header: {
                            Label("Épinglées", systemImage: "pin.fill")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundColor(notesTint)
                                .textCase(nil)
                        }
                    }

                    if !unpinned.isEmpty {
                        Section {
                            ForEach(unpinned) { note in
                                listNoteRow(for: note)
                            }
                        } header: {
                            if !pinned.isEmpty {
                                Text("Notes")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundColor(.secondary)
                                    .textCase(nil)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }

            // Hidden link for newly created note
            NavigationLink(
                isActive: Binding(
                    get: { selectedNoteIDForPush != nil },
                    set: { active in
                        if !active {
                            if let nid = selectedNoteIDForPush {
                                store.removeIfEmpty(id: nid)
                            }
                            selectedNoteIDForPush = nil
                        }
                    }
                ),
                destination: {
                    if let nid = selectedNoteIDForPush {
                        LocalNoteEditorView(noteID: nid, notesTint: notesTint, onDismissEditor: {
                            selectedNoteIDForPush = nil
                        })
                    } else {
                        EmptyView()
                    }
                },
                label: { EmptyView() }
            )
            .hidden()

            // Floating Bottom Status & Compose Bar
            HStack {
                if scope == .recentlyDeleted && !filteredNotes.isEmpty {
                    Button("Vider", role: .destructive) {
                        store.emptyTrash()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                } else {
                    Color.clear.frame(width: 42, height: 42)
                }

                Spacer()

                Text("\(filteredNotes.count) note\(filteredNotes.count > 1 ? "s" : "")")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .onLongPressGesture(minimumDuration: 1.0) {
                        onSecretHeaderHold()
                    }

                Spacer()

                if scope != .recentlyDeleted {
                    Button {
                        let targetFolder: UUID
                        if case .folder(let fid) = scope {
                            targetFolder = fid
                        } else {
                            targetFolder = LocalNoteFolder.defaultNotesFolderID
                        }
                        let created = store.createNote(in: targetFolder)
                        selectedNoteIDForPush = created.id
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.72, blue: 0.12),
                                        Color(red: 0.94, green: 0.54, blue: 0.02)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Circle()
                            )
                            .shadow(color: Color.orange.opacity(0.32), radius: 8, x: 0, y: 4)
                    }
                } else {
                    Color.clear.frame(width: 42, height: 42)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        isGalleryMode.toggle()
                    }
                } label: {
                    Image(systemName: isGalleryMode ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
        .searchable(text: $searchText, prompt: "Rechercher")
        .onChange(of: searchText) { newValue in
            if security.checkSecretUnlockFromNotesSearch(newValue) {
                searchText = ""
            }
        }
        .confirmationDialog("Déplacer la note vers…", isPresented: $showMoveFolderDialog, titleVisibility: .visible) {
            ForEach(store.folders) { folder in
                Button(folder.name) {
                    if let nid = moveTargetNoteID {
                        store.moveNote(id: nid, toFolder: folder.id)
                    }
                }
            }
            Button("Annuler", role: .cancel) {}
        }
    }

    private func galleryPaperCard(for note: LocalNoteItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Miniature Paper Sheet Preview
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(UIColor.secondarySystemGroupedBackground))

                // Top warm Apple Notes accent bar
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.72, blue: 0.14),
                            Color(red: 0.95, green: 0.54, blue: 0.04)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 5)
                    Spacer()
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(note.displayTitle)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if note.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10))
                                .foregroundColor(notesTint)
                        }
                    }

                    Text(note.content.isEmpty ? "Note vide" : note.content)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(5)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)

                    if let summary = note.checklistSummary {
                        HStack(spacing: 4) {
                            Image(systemName: "checklist")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(summary.checked)/\(summary.total)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundColor(notesTint)
                    }
                }
                .padding(12)
                .padding(.top, 3)
            }
            .frame(height: 146)
            .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: 3)

            // Caption below miniature card
            VStack(alignment: .leading, spacing: 1) {
                Text(note.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(Self.shortDateLabel(for: note.updatedAt))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 4)
        }
    }

    private func listNoteRow(for note: LocalNoteItem) -> some View {
        NavigationLink {
            LocalNoteEditorView(noteID: note.id, notesTint: notesTint, onDismissEditor: {})
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(note.displayTitle)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer()
                    if let summary = note.checklistSummary {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                            Text("\(summary.checked)/\(summary.total)")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundColor(notesTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(notesTint.opacity(0.13), in: Capsule())
                    }
                }

                HStack(spacing: 6) {
                    Text(Self.shortDateLabel(for: note.updatedAt))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(.secondary)
                    Text(note.previewSubtitle)
                        .font(.system(size: 13.5))
                        .foregroundColor(.secondary.opacity(0.78))
                        .lineLimit(1)
                }

                if scope == .allNotes,
                   let folder = store.folders.first(where: { $0.id == note.folderID }) {
                    HStack(spacing: 4) {
                        Image(systemName: folder.systemImage)
                            .font(.system(size: 10.5))
                        Text(folder.name)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(.secondary.opacity(0.75))
                }
            }
            .padding(.vertical, 4)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if scope == .recentlyDeleted {
                Button {
                    store.restoreNote(id: note.id)
                } label: {
                    Label("Récupérer", systemImage: "arrow.uturn.backward")
                }
                .tint(.indigo)
            } else {
                Button {
                    store.togglePin(id: note.id)
                } label: {
                    Label(note.isPinned ? "Désépingler" : "Épingler", systemImage: note.isPinned ? "pin.slash.fill" : "pin.fill")
                }
                .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if scope == .recentlyDeleted {
                Button(role: .destructive) {
                    store.permanentlyDeleteNote(id: note.id)
                } label: {
                    Label("Supprimer", systemImage: "trash.fill")
                }
            } else {
                Button(role: .destructive) {
                    store.softDeleteNote(id: note.id)
                } label: {
                    Label("Supprimer", systemImage: "trash.fill")
                }
                if store.folders.count > 1 {
                    Button {
                        moveTargetNoteID = note.id
                        showMoveFolderDialog = true
                    } label: {
                        Label("Déplacer", systemImage: "folder")
                    }
                    .tint(.blue)
                }
            }
        }
        .contextMenu {
            noteContextMenu(for: note)
        }
    }

    @ViewBuilder
    private func noteContextMenu(for note: LocalNoteItem) -> some View {
        if scope == .recentlyDeleted {
            Button {
                store.restoreNote(id: note.id)
            } label: {
                Label("Récupérer la note", systemImage: "arrow.uturn.backward")
            }
            Button(role: .destructive) {
                store.permanentlyDeleteNote(id: note.id)
            } label: {
                Label("Supprimer définitivement", systemImage: "trash")
            }
        } else {
            Button {
                store.togglePin(id: note.id)
            } label: {
                Label(note.isPinned ? "Désépingler" : "Épingler en haut", systemImage: note.isPinned ? "pin.slash" : "pin")
            }
            if store.folders.count > 1 {
                Button {
                    moveTargetNoteID = note.id
                    showMoveFolderDialog = true
                } label: {
                    Label("Déplacer vers un dossier…", systemImage: "folder")
                }
            }
            Button(role: .destructive) {
                store.softDeleteNote(id: note.id)
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
        }
    }

    private static func shortDateLabel(for date: Date) -> String {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        if cal.isDateInToday(date) {
            fmt.dateFormat = "HH:mm"
            return fmt.string(from: date)
        } else if cal.isDateInYesterday(date) {
            return "Hier"
        } else {
            fmt.dateFormat = "dd/MM/yyyy"
            return fmt.string(from: date)
        }
    }
}

// MARK: - Studio-Grade Local Apple Note Editor with Paper Textures

struct LocalNoteEditorView: View {
    @ObservedObject var store = LocalNotesStore.shared
    @ObservedObject var security = NotesSecurityManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let noteID: UUID
    let notesTint: Color
    var onDismissEditor: () -> Void

    @State private var draftTitle: String = ""
    @State private var draftBody: String = ""
    @State private var paperStyle: LocalNotePaperStyle = .plain
    @State private var didLoad = false
    @State private var showShareSheet = false
    @State private var duplicatedToast = false

    @FocusState private var focusedField: EditorField?

    private enum EditorField {
        case title
        case body
    }

    private var currentNote: LocalNoteItem? {
        store.notes.first(where: { $0.id == noteID })
    }

    private var shareableText: String {
        let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return draftBody }
        return draftBody.isEmpty ? title : "\(title)\n\n\(draftBody)"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Subtle Paper Texture Background (Plain / Ruled / Grid)
            NotePaperCanvasBackground(style: paperStyle)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Timestamp & Word Count Pill
                if let note = currentNote {
                    HStack(spacing: 6) {
                        Text(Self.fullTimestamp(for: note.updatedAt))
                        Text("•")
                        Text("\(wordCount) mot\(wordCount > 1 ? "s" : "")")
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                }

                // Large Bold Apple Notes Title Field
                TextField("Titre de la note", text: $draftTitle)
                    .focused($focusedField, equals: .title)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .submitLabel(.next)
                    .onSubmit {
                        focusedField = .body
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
                    .onChange(of: draftTitle) { newValue in
                        if let stripped = security.checkAndStripSecretTokenInNote(newValue) {
                            draftTitle = stripped
                            store.updateNote(id: noteID, title: stripped, content: draftBody, paperStyle: paperStyle)
                            return
                        }
                        store.updateNote(id: noteID, title: newValue, content: draftBody, paperStyle: paperStyle)
                    }

                // Interactive Checklist Action Strip when checkboxes are present
                if draftBody.contains("☐ ") || draftBody.contains("☑ ") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button {
                                toggleNextCheckbox()
                            } label: {
                                Label("Cocher / Décocher tâche", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(notesTint.opacity(0.15), in: Capsule())
                                    .foregroundColor(notesTint)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 4)
                    }
                }

                // Transparent Rich Body TextEditor over Paper Canvas
                TextEditor(text: $draftBody)
                    .focused($focusedField, equals: .body)
                    .font(.system(size: 17, weight: .regular))
                    .notesHideScrollBackground()
                    .background(Color.clear)
                    .padding(.horizontal, 15)
                    .padding(.bottom, 68)
                    .onChange(of: draftBody) { newValue in
                        if let stripped = security.checkAndStripSecretTokenInNote(newValue) {
                            draftBody = stripped
                            store.updateNote(id: noteID, title: draftTitle, content: stripped, paperStyle: paperStyle)
                            return
                        }
                        store.updateNote(id: noteID, title: draftTitle, content: newValue, paperStyle: paperStyle)
                    }
            }

            // Floating Translucent Apple Notes Formatting Capsule
            HStack(spacing: 20) {
                Button {
                    appendLine("☐ ")
                } label: {
                    Image(systemName: "checklist")
                        .font(.system(size: 18, weight: .semibold))
                }

                Button {
                    appendLine("• ")
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 18, weight: .semibold))
                }

                Button {
                    appendLine("──────────────\n")
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 18, weight: .semibold))
                }

                Menu {
                    ForEach(LocalNotePaperStyle.allCases) { style in
                        Button {
                            paperStyle = style
                            store.updateNote(id: noteID, title: draftTitle, content: draftBody, paperStyle: style)
                        } label: {
                            Label(style.title, systemImage: paperStyle == style ? "checkmark" : style.iconName)
                        }
                    }
                } label: {
                    Image(systemName: "squareshape.split.3x3")
                        .font(.system(size: 17.5, weight: .semibold))
                }

                Spacer()

                Button {
                    let created = store.createNote(in: currentNote?.folderID)
                    draftTitle = created.title
                    draftBody = created.content
                    paperStyle = created.paperStyle
                    focusedField = .title
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 18.5, weight: .bold))
                }
            }
            .foregroundColor(notesTint)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
            )
            .shadow(color: Color.black.opacity(0.10), radius: 12, x: 0, y: 4)
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 14) {
                    if let note = currentNote {
                        Button {
                            store.togglePin(id: note.id)
                        } label: {
                            Image(systemName: note.isPinned ? "pin.fill" : "pin")
                                .font(.system(size: 16, weight: .semibold))
                        }

                        Menu {
                            Picker("Papier", selection: $paperStyle) {
                                ForEach(LocalNotePaperStyle.allCases) { s in
                                    Label(s.title, systemImage: s.iconName).tag(s)
                                }
                            }
                            .onChange(of: paperStyle) { newStyle in
                                store.updateNote(id: noteID, title: draftTitle, content: draftBody, paperStyle: newStyle)
                            }

                            Button {
                                UIPasteboard.general.string = "\(draftTitle)\n\(draftBody)"
                            } label: {
                                Label("Copier la note", systemImage: "doc.on.doc")
                            }

                            Button {
                                showShareSheet = true
                            } label: {
                                Label("Partager…", systemImage: "square.and.arrow.up")
                            }

                            Button {
                                let copyTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "Copie"
                                    : "\(draftTitle) (copie)"
                                _ = store.createNote(in: note.folderID, title: copyTitle, initialText: draftBody)
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                duplicatedToast = true
                            } label: {
                                Label("Dupliquer", systemImage: "plus.square.on.square")
                            }

                            Button {
                                let formatter = DateFormatter()
                                formatter.locale = Locale(identifier: "fr_FR")
                                formatter.dateStyle = .full
                                formatter.timeStyle = .short
                                let stamp = formatter.string(from: Date())
                                draftBody = draftBody.isEmpty ? stamp : draftBody + "\n" + stamp
                                store.updateNote(id: noteID, title: draftTitle, content: draftBody)
                            } label: {
                                Label("Insérer la date et l'heure", systemImage: "calendar.badge.clock")
                            }

                            Button(role: .destructive) {
                                store.softDeleteNote(id: note.id)
                                onDismissEditor()
                                dismiss()
                            } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 18))
                        }
                    }

                    if focusedField != nil {
                        Button("OK") {
                            focusedField = nil
                        }
                        .font(.system(size: 16.5, weight: .bold))
                    }
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ActivityViewController(activityItems: [shareableText])
        }
        .alert("Note dupliquée", isPresented: $duplicatedToast) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Une copie a été ajoutée dans le même dossier.")
        }
        .onAppear {
            if !didLoad {
                didLoad = true
                draftTitle = currentNote?.title ?? ""
                draftBody = currentNote?.content ?? ""
                paperStyle = currentNote?.paperStyle ?? .plain
                if draftTitle.isEmpty && draftBody.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        focusedField = .title
                    }
                }
            }
        }
        .onDisappear {
            store.removeIfEmpty(id: noteID)
        }
    }

    private var wordCount: Int {
        "\(draftTitle) \(draftBody)".split { $0.isWhitespace || $0.isNewline }.count
    }

    private func appendLine(_ prefix: String) {
        if draftBody.isEmpty || draftBody.hasSuffix("\n") {
            draftBody += prefix
        } else {
            draftBody += "\n" + prefix
        }
        focusedField = .body
    }

    private func toggleNextCheckbox() {
        if let range = draftBody.range(of: "☐ ") {
            draftBody.replaceSubrange(range, with: "☑ ")
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else if let range = draftBody.range(of: "☑ ") {
            draftBody.replaceSubrange(range, with: "☐ ")
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    private static func fullTimestamp(for date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.dateFormat = "d MMMM yyyy 'à' HH:mm"
        return fmt.string(from: date)
    }
}

// MARK: - Subtle Apple Notes Paper Canvas (Plain / Ruled / Grid)

private struct NotePaperCanvasBackground: View {
    let style: LocalNotePaperStyle
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark
                ? Color(red: 0.09, green: 0.09, blue: 0.10)
                : Color(red: 0.995, green: 0.992, blue: 0.982))

            if style != .plain {
                Canvas { context, size in
                    let lineColor = colorScheme == .dark
                        ? Color.white.opacity(0.055)
                        : Color.black.opacity(0.055)
                    let spacing: CGFloat = 28

                    var y: CGFloat = 96
                    while y < size.height {
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(path, with: .color(lineColor), lineWidth: 0.6)
                        y += spacing
                    }

                    if style == .grid {
                        var x: CGFloat = 24
                        while x < size.width {
                            var vPath = Path()
                            vPath.move(to: CGPoint(x: x, y: 96))
                            vPath.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(vPath, with: .color(lineColor), lineWidth: 0.6)
                            x += spacing
                        }
                    }
                }
            }
        }
    }
}

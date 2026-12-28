//
//  LocalNotesStore.swift
//  Note's
//
//  100% Local-Only Apple Notes Persistence Engine (Zero iCloud / Zero CloudKit)
//

import Foundation
import SwiftUI

enum LocalNotePaperStyle: String, Codable, CaseIterable, Identifiable {
    case plain = "plain"
    case ruled = "ruled"
    case grid = "grid"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: return "Papier uni"
        case .ruled: return "Lignes fines"
        case .grid: return "Quadrillé"
        }
    }

    var iconName: String {
        switch self {
        case .plain: return "doc"
        case .ruled: return "line.3.horizontal"
        case .grid: return "squareshape.split.3x3"
        }
    }
}

struct LocalNoteFolder: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var systemImage: String
    var createdAt: Date

    static let defaultNotesFolderID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
}

struct LocalNoteItem: Identifiable, Codable, Hashable {
    var id: UUID
    var folderID: UUID
    var title: String
    var content: String
    var isPinned: Bool
    var isDeleted: Bool
    var paperStyle: LocalNotePaperStyle
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, folderID, title, content, isPinned, isDeleted, paperStyle, createdAt, updatedAt
    }

    init(
        id: UUID = UUID(),
        folderID: UUID,
        title: String = "",
        content: String = "",
        isPinned: Bool = false,
        isDeleted: Bool = false,
        paperStyle: LocalNotePaperStyle = .plain,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.folderID = folderID
        self.title = title
        self.content = content
        self.isPinned = isPinned
        self.isDeleted = isDeleted
        self.paperStyle = paperStyle
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // Backward-compatible decoder so v1.0.0 local notes migrate seamlessly
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.folderID = try c.decode(UUID.self, forKey: .folderID)
        let rawContent = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        if let explicitTitle = try c.decodeIfPresent(String.self, forKey: .title) {
            self.title = explicitTitle
            self.content = rawContent
        } else {
            // Migrate v1 single-string content: split first line into title
            let parts = rawContent.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            self.title = parts.first.map(String.init) ?? ""
            self.content = parts.count > 1 ? String(parts[1]) : ""
        }
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        self.paperStyle = try c.decodeIfPresent(LocalNotePaperStyle.self, forKey: .paperStyle) ?? .plain
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    var displayTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        let firstLine = content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? ""
        let cleaned = firstLine
            .replacingOccurrences(of: "☐ ", with: "")
            .replacingOccurrences(of: "☑ ", with: "")
            .replacingOccurrences(of: "• ", with: "")
        return cleaned.isEmpty ? "Nouvelle note" : cleaned
    }

    var previewSubtitle: String {
        let lines = content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return lines.first ?? "Aucun texte supplémentaire"
        }
        return lines.count > 1 ? lines[1] : "Aucun texte supplémentaire"
    }

    var hasChecklists: Bool {
        content.contains("☐ ") || content.contains("☑ ")
    }

    var checklistSummary: (checked: Int, total: Int)? {
        let unchecked = content.components(separatedBy: "☐ ").count - 1
        let checked = content.components(separatedBy: "☑ ").count - 1
        let total = unchecked + checked
        return total > 0 ? (checked, total) : nil
    }

    var combinedSearchableText: String {
        "\(title)\n\(content)"
    }
}

@MainActor
final class LocalNotesStore: ObservableObject {
    static let shared = LocalNotesStore()

    @Published var folders: [LocalNoteFolder] = []
    @Published var notes: [LocalNoteItem] = []

    private struct LocalDatabase: Codable {
        var folders: [LocalNoteFolder]
        var notes: [LocalNoteItem]
    }

    private let storageFileName = "local_notes_on_device_v1.json"

    private init() {
        loadFromLocalDisk()
    }

    private var localStorageURL: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = appSupport.appendingPathComponent("LocalNotesOnDevice", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            var mutableFolder = folder
            try? mutableFolder.setResourceValues(resourceValues)
        }
        return folder.appendingPathComponent(storageFileName)
    }

    func loadFromLocalDisk() {
        if let url = localStorageURL,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(LocalDatabase.self, from: data) {
            self.folders = decoded.folders
            self.notes = decoded.notes
            ensureDefaultFolder()
            return
        }

        let defaultFolder = LocalNoteFolder(
            id: LocalNoteFolder.defaultNotesFolderID,
            name: "Notes",
            systemImage: "folder",
            createdAt: Date()
        )
        let personalFolder = LocalNoteFolder(
            id: UUID(),
            name: "Idées & Projets",
            systemImage: "lightbulb",
            createdAt: Date()
        )
        let now = Date()
        let starter1 = LocalNoteItem(
            folderID: LocalNoteFolder.defaultNotesFolderID,
            title: "Liste de courses",
            content: "☐ Pain au levain\n☐ Café en grains torréfié\n☐ Avocats & citrons\n☑ Eau pétillante\n☑ Huile d'olive bio",
            isPinned: true,
            isDeleted: false,
            paperStyle: .plain,
            createdAt: now.addingTimeInterval(-5400),
            updatedAt: now.addingTimeInterval(-1800)
        )
        let starter2 = LocalNoteItem(
            folderID: personalFolder.id,
            title: "À organiser cette semaine",
            content: "• Réserver une table pour samedi soir\n• Vérifier les horaires du train\n• Sauvegarder les documents importants",
            isPinned: false,
            isDeleted: false,
            paperStyle: .ruled,
            createdAt: now.addingTimeInterval(-86400 * 2),
            updatedAt: now.addingTimeInterval(-86400)
        )

        self.folders = [defaultFolder, personalFolder]
        self.notes = [starter1, starter2]
        saveToLocalDisk()
    }

    private func ensureDefaultFolder() {
        if !folders.contains(where: { $0.id == LocalNoteFolder.defaultNotesFolderID }) {
            folders.insert(
                LocalNoteFolder(
                    id: LocalNoteFolder.defaultNotesFolderID,
                    name: "Notes",
                    systemImage: "folder",
                    createdAt: Date()
                ),
                at: 0
            )
        }
    }

    func saveToLocalDisk() {
        guard let url = localStorageURL else { return }
        let db = LocalDatabase(folders: folders, notes: notes)
        if let data = try? JSONEncoder().encode(db) {
            try? data.write(to: url, options: [.atomic])
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            var mutableURL = url
            try? mutableURL.setResourceValues(rv)
        }
        NotesAutoBackupManager.shared.noteDataChanged("notes")
    }

    // MARK: - Counts & Smart Metrics

    var activeNotesCount: Int {
        notes.filter { !$0.isDeleted }.count
    }

    var pinnedNotesCount: Int {
        notes.filter { !$0.isDeleted && $0.isPinned }.count
    }

    var checklistNotesCount: Int {
        notes.filter { !$0.isDeleted && $0.hasChecklists }.count
    }

    var todayNotesCount: Int {
        notes.filter { !$0.isDeleted && Calendar.current.isDateInToday($0.updatedAt) }.count
    }

    var deletedNotesCount: Int {
        notes.filter { $0.isDeleted }.count
    }

    func countForFolder(_ folderID: UUID) -> Int {
        notes.filter { !$0.isDeleted && $0.folderID == folderID }.count
    }

    // MARK: - CRUD

    @discardableResult
    func createNote(in folderID: UUID? = nil, title: String = "", initialText: String = "") -> LocalNoteItem {
        let targetFolder = folderID ?? LocalNoteFolder.defaultNotesFolderID
        let item = LocalNoteItem(
            folderID: targetFolder,
            title: title,
            content: initialText,
            isPinned: false,
            isDeleted: false,
            paperStyle: .plain,
            createdAt: Date(),
            updatedAt: Date()
        )
        notes.insert(item, at: 0)
        saveToLocalDisk()
        return item
    }

    func updateNote(id: UUID, title: String, content: String, paperStyle: LocalNotePaperStyle? = nil) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        var changed = false
        if notes[idx].title != title {
            notes[idx].title = title
            changed = true
        }
        if notes[idx].content != content {
            notes[idx].content = content
            changed = true
        }
        if let paperStyle, notes[idx].paperStyle != paperStyle {
            notes[idx].paperStyle = paperStyle
            changed = true
        }
        if changed {
            notes[idx].updatedAt = Date()
            saveToLocalDisk()
        }
    }

    func togglePin(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isPinned.toggle()
        saveToLocalDisk()
    }

    func moveNote(id: UUID, toFolder folderID: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].folderID = folderID
        notes[idx].isDeleted = false
        notes[idx].updatedAt = Date()
        saveToLocalDisk()
    }

    func softDeleteNote(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isDeleted = true
        notes[idx].isPinned = false
        notes[idx].updatedAt = Date()
        saveToLocalDisk()
    }

    func restoreNote(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isDeleted = false
        notes[idx].updatedAt = Date()
        saveToLocalDisk()
    }

    func permanentlyDeleteNote(id: UUID) {
        notes.removeAll { $0.id == id }
        saveToLocalDisk()
    }

    func emptyTrash() {
        notes.removeAll { $0.isDeleted }
        saveToLocalDisk()
    }

    func addFolder(name: String, icon: String = "folder") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let folder = LocalNoteFolder(
            id: UUID(),
            name: trimmed,
            systemImage: icon,
            createdAt: Date()
        )
        folders.append(folder)
        saveToLocalDisk()
    }

    func deleteFolder(_ folder: LocalNoteFolder) {
        guard folder.id != LocalNoteFolder.defaultNotesFolderID else { return }
        for idx in notes.indices where notes[idx].folderID == folder.id {
            notes[idx].folderID = LocalNoteFolder.defaultNotesFolderID
        }
        folders.removeAll { $0.id == folder.id }
        saveToLocalDisk()
    }

    func removeIfEmpty(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        let emptyTitle = notes[idx].title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emptyBody = notes[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if emptyTitle && emptyBody {
            notes.remove(at: idx)
            saveToLocalDisk()
        }
    }
}

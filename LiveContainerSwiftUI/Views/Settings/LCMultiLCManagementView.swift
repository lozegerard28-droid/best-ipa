//
//  LCMultiLCManagementView.swift
//  LiveContainer
//
//  Created by s s on 2025/9/1.
//  Note's: download links for the other Note's copies + launch priority
//  of the installed copies for shared apps.
//

import SwiftUI

private let multiLCLaunchPriorityKey = "LCMultiLaunchPriority"

struct LaunchPriorityLC: Identifiable, Hashable {
    let scheme: String
    let displayName: String

    var id: String { scheme }
}

private let knownLiveContainers = [
    LaunchPriorityLC(scheme: "livecontainer", displayName: "Note's"),
    LaunchPriorityLC(scheme: "notes2", displayName: "Note's 2"),
    LaunchPriorityLC(scheme: "notes3", displayName: "Note's 3")
]

struct NotesCopyDownloadButton : View {
    @State var detected: Bool
    let name: String
    let url: URL

    init(name: String, scheme: String, urlString: String) {
        self._detected = State(initialValue: UIApplication.shared.canOpenURL(URL(string: "\(scheme)://")!))
        self.name = name
        self.url = URL(string: urlString)!
    }

    var body: some View {
        Link(destination: url) {
            HStack {
                Text(name)
                Spacer()
                if detected {
                    Text("✓")
                        .foregroundStyle(.green)
                } else {
                    Text("↓")
                        .foregroundStyle(.gray)
                }
            }
        }
    }
}

struct LCMultiLCManagementView : View {
    @State var launchPriorityItems: [LaunchPriorityLC] = []

    var body: some View {
        Form {
            Section {
                NotesCopyDownloadButton(name: "Note's 2", scheme: "notes2",
                    urlString: "https://github.com/anonymousdev-1/Note-s/releases/latest/download/Notes-2.ipa")
                NotesCopyDownloadButton(name: "Note's 3", scheme: "notes3",
                    urlString: "https://github.com/anonymousdev-1/Note-s/releases/latest/download/Notes-3.ipa")
            } header: {
                Text("lc.settings.multiLCInstall".loc)
            }

            Section {
                ForEach(launchPriorityItems) { item in
                    Text(item.displayName)
                }
                .onMove { source, destination in
                    launchPriorityItems.move(fromOffsets: source, toOffset: destination)
                    saveLaunchPriority()
                }
            } header: {
                Text("lc.settings.multiLCLaunchPriority".loc)
            } footer: {
                Text("lc.settings.multiLCLaunchPriorityDesc".loc)
            }
        }
        .environment(\.editMode, .constant(.active))
        .onAppear {
            reloadLaunchPriorityItems()
        }
        .navigationTitle("lc.settings.multiLC".loc)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func isInstalled(scheme: String) -> Bool {
        guard let url = URL(string: "\(scheme)://") else {
            return false
        }
        return UIApplication.shared.canOpenURL(url)
    }

    private func reloadLaunchPriorityItems() {
        let installedItems = knownLiveContainers.filter { isInstalled(scheme: $0.scheme) }
        let installedByScheme = Dictionary(uniqueKeysWithValues: installedItems.map { ($0.scheme, $0) })
        let installedSchemes = Set(installedItems.map(\.scheme))
        let savedSchemes = LCUtils.appGroupUserDefault.array(forKey: multiLCLaunchPriorityKey) as? [String] ?? []
        var orderedSchemes: [String] = []

        for rawScheme in savedSchemes {
            let scheme = rawScheme.lowercased()
            guard installedSchemes.contains(scheme), !orderedSchemes.contains(scheme) else {
                continue
            }
            orderedSchemes.append(scheme)
        }

        for item in installedItems {
            if !orderedSchemes.contains(item.scheme) {
                orderedSchemes.append(item.scheme)
            }
        }

        launchPriorityItems = orderedSchemes.compactMap { installedByScheme[$0] }
        saveLaunchPriority()
    }

    private func saveLaunchPriority() {
        LCUtils.appGroupUserDefault.set(launchPriorityItems.map(\.scheme), forKey: multiLCLaunchPriorityKey)
    }
}

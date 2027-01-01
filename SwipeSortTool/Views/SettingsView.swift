import SwiftUI

struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, gestures, about

        var id: Self { self }

        var title: String {
            switch self {
            case .general: "General"
            case .gestures: "Gestures"
            case .about: "About"
            }
        }
    }

    @AppStorage(SettingsKey.sortOrder) private var sortOrder: SortOrder = .newestFirst
    @AppStorage(SettingsKey.includeSubfolders) private var includeSubfolders = true
    @AppStorage(SettingsKey.fileFilter) private var fileFilter: FileFilter = .all
    @AppStorage(SettingsKey.minimumAge) private var minimumAge: MinimumAge = .any
    @AppStorage(SettingsKey.duplicateMinimumSize) private var duplicateMinimumSize: DuplicateMinimumSize = .hundredKB
    @AppStorage(SettingsKey.trackpadSwipeFingers) private var trackpadFingers: TrackpadSwipeFingers = .two
    @AppStorage(SettingsKey.mouseSwipeFingers) private var mouseFingers: MouseSwipeFingers = .one

    /// The height of the window the sheet sits in, so a long form scrolls rather than spill out.
    var availableHeight: CGFloat = 860

    @Environment(\.dismiss) private var dismiss
    private var updater = Updater.shared
    @State private var tab: Tab = .general
    /// The sections opened so far. Building all of them would hold up the sheet.
    @State private var opened: Set<Tab> = [.general]
    /// The height of the tallest section. It starts at About's, which isn't built at first.
    @State private var contentHeight = Self.tallest
    private static var tallest: CGFloat = 780

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 30)
                .padding(.top, 22)

            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 4)

            ScrollView {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        guard height > contentHeight else { return }
                        contentHeight = height
                        Self.tallest = height
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: contentHeight > 0 ? min(contentHeight, max(availableHeight - 210, 240)) : nil)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 480)
    }

    /// The sections opened so far, with only the chosen one showing. The sheet keeps the height of
    /// the tallest, so it doesn't resize and the section buttons don't jump when you switch.
    private var content: some View {
        ZStack(alignment: .top) {
            section(.general) { generalForm }
            if opened.contains(.gestures) { section(.gestures) { gesturesForm } }
            if opened.contains(.about) { section(.about) { aboutForm } }
        }
        .onChange(of: tab) { opened.insert(tab) }
    }

    private func section(_ which: Tab, @ViewBuilder _ form: () -> some View) -> some View {
        let shown = tab == which
        return form()
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }

    // MARK: General

    private var generalForm: some View {
        Form {
            Section {
                Toggle("Include files in subfolders", isOn: $includeSubfolders)
                Picker("Show", selection: $fileFilter) {
                    ForEach(FileFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                Picker("Age", selection: $minimumAge) {
                    ForEach(MinimumAge.allCases) { age in
                        Text(age.title).tag(age)
                    }
                }
            } header: {
                Text("Scanning")
            } footer: {
                note("A file’s age counts from when it was created or last changed, whichever is later. Finding duplicates looks at files of any age.")
            }

            Section("Order") {
                Picker("Go through files", selection: $sortOrder) {
                    ForEach(SortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
            }

            Section {
                Picker("Ignore files smaller than", selection: $duplicateMinimumSize) {
                    ForEach(DuplicateMinimumSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
            } header: {
                Text("Duplicates")
            } footer: {
                note("Files are matched by their contents, not their names. Empty files are never matched.")
            }

            Section {
                note("Hidden files, apps and system folders such as Library are always skipped. Changes here apply the next time you open a folder.")
            }
        }
        .settingsFormStyle()
    }

    // MARK: Gestures

    private var gesturesForm: some View {
        Form {
            Section {
                Picker("Trackpad", selection: $trackpadFingers) {
                    ForEach(TrackpadSwipeFingers.allCases) { Text($0.title).tag($0) }
                }
                Picker("Magic Mouse", selection: $mouseFingers) {
                    ForEach(MouseSwipeFingers.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Swipe Gestures")
            } footer: {
                gestureNotes
            }

            Section("Swipe Directions") {
                LabeledContent("Right", value: "Keep")
                LabeledContent("Left", value: "Move to Trash")
                LabeledContent("Up", value: "Decide Later")
                LabeledContent("Down", value: "Move to the last folder used")
            }

            Section {
                note("The arrow keys and the buttons under the card do the same, and the keys 1 to 9 move a file to a pinned folder. Press Return to rename the file on the card. Changes here apply right away.")
            }
        }
        .settingsFormStyle()
    }

    /// What the swipes do, and any macOS gesture that would take the same fingers.
    @ViewBuilder
    private var gestureNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Swipe over the card to keep, trash, move or set a file aside.")
            if trackpadFingers == .three && SystemGestures.trackpadUsesThreeFingers {
                conflict("macOS also uses three-finger swipes or three-finger drag on the trackpad. Change them to four fingers or turn them off so they don’t compete.",
                         button: "Open Trackpad Settings", url: SystemGestures.trackpadSettingsURL)
            }
            if mouseFingers == .two && SystemGestures.mouseUsesTwoFingers {
                conflict("macOS also switches between full-screen apps when you swipe with two fingers on the Magic Mouse. Turn that off in More Gestures so it doesn’t compete.",
                         button: "Open Mouse Settings", url: SystemGestures.mouseSettingsURL)
            }
            if (trackpadFingers == .three || mouseFingers == .two) && !TouchDevices.shared.isAvailable {
                Label("This Mac doesn’t report finger touches, so only two-finger trackpad and one-finger Magic Mouse swipes work.", systemImage: "exclamationmark.triangle")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func conflict(_ text: String, button: String, url: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(text, systemImage: "exclamationmark.triangle")
            Button(button) { NSWorkspace.shared.open(url) }
                .buttonStyle(.link)
                .foregroundStyle(.tint)
        }
    }

    // MARK: About

    private var aboutForm: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                    Text(AppInfo.name)
                        .font(.title2.weight(.semibold))
                    Text("Version \(AppInfo.version) (\(AppInfo.build))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Sort any folder one file at a time with a swipe, and find duplicate files.")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.setAutomaticallyChecksForUpdates($0) }
                ))
                LabeledContent("Version \(AppInfo.version)") {
                    CheckForUpdatesButton()
                }
            } header: {
                Text("Updates")
            } footer: {
                note("New versions are published on GitHub.")
            }

            Section("Links") {
                link("GitHub Repository", systemImage: "chevron.left.forwardslash.chevron.right", url: AppLinks.repository)
                link("Release Notes", systemImage: "doc.text", url: AppLinks.releases)
                link("Report an Issue", systemImage: "exclamationmark.bubble", url: AppLinks.newIssue)
                link("License: GNU GPL v3", systemImage: "scroll", url: AppLinks.license)
                link("Acknowledgements", systemImage: "heart", url: AppLinks.thirdPartyNotices)
            }

            Section("Privacy") {
                Label("Works entirely on this Mac and collects no data. It goes online only to check GitHub for a new version.", systemImage: "lock.shield")
                Label("Files you remove go to the Trash, so you can put them back until you empty it.", systemImage: "trash")
            }
        }
        .settingsFormStyle()
    }

    private func link(_ title: String, systemImage: String, url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Image(systemName: systemImage)
                    .frame(width: 20)
                Text(title)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .help(url.absoluteString)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

private extension View {
    /// A grouped form that sizes to its contents, so the sheet's own scroll view does the scrolling.
    func settingsFormStyle() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The app's name and version, as its Info.plist gives them.
enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "SwipeSortTool"
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}

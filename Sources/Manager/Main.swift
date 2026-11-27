import AppKit
import FinderSync
import Carbon
import SwiftUI
import UniformTypeIdentifiers

private let builtInExtensions = """
7z aac aiff avi avif bmp c cpp css csv doc docx epub flac gif gz heic html ico
jpeg jpg js json log m4a m4v md mkv mov mp3 mp4 numbers pages pdf png ppt pptx
psd py rar rtf sh svg tar tiff toml ts txt wav webm webp xls xlsx xml yaml yml zip
""".split(whereSeparator: \.isWhitespace).map(String.init)

private func appName(_ url: URL) -> String {
    let bundle = Bundle(url: url)
    return (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
        ?? url.deletingPathExtension().lastPathComponent
}

private enum InterfaceLanguage: String, CaseIterable {
    case system, simplifiedChinese, english

    var identifier: String {
        switch self {
        case .system:
            return Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-Hans" : "en"
        case .simplifiedChinese: return "zh-Hans"
        case .english: return "en"
        }
    }

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        let localizedBundle = Bundle.main.path(forResource: identifier, ofType: "lproj").flatMap(Bundle.init(path:))
        let value = localizedBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? value : String(format: value, locale: Locale(identifier: identifier), arguments: arguments)
    }
}

private final class FinderService: NSObject, ObservableObject, NSApplicationDelegate {
    @Published var pendingSuffix: String?
    var openManager: (() -> Void)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSUpdateDynamicServices()
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleOpenURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleOpenURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let address = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: address) else { return }
        handleLink(url)
    }

    @objc(setDefaultOpeningApp:userData:error:)
    func setDefaultOpeningApp(_ pasteboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        let language = UserDefaults.standard.string(forKey: "interfaceLanguage")
            .flatMap(InterfaceLanguage.init(rawValue:)) ?? .system
        guard files.count == 1, let file = files.first, file.isFileURL,
              (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false,
              isSuffix(normalizedSuffix(file.pathExtension)) else {
            error?.pointee = language.text("请选择单个带后缀的文件。") as NSString
            return
        }
        showManager(for: normalizedSuffix(file.pathExtension))
    }

    func handleLink(_ url: URL) {
        guard url.scheme == "local-file-associations", url.host == "extension",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 1, items[0].name == "suffix",
              let suffix = items[0].value, isSuffix(suffix) else { return }
        showManager(for: suffix)
    }

    private func showManager(for suffix: String) {
        pendingSuffix = suffix
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("manager") == true }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openManager?()
        }
    }
}

private let accent = Color(red: 0.25, green: 0.39, blue: 0.93)

private func normalizedSuffix(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
}

private func isSuffix(_ value: String) -> Bool {
    value.wholeMatch(of: /[a-z0-9][a-z0-9_+-]{0,63}/) != nil
}

private func installedExtensions() -> Set<String> {
    let manager = FileManager.default
    let roots = [URL(fileURLWithPath: "/Applications"),
                 URL(fileURLWithPath: "/System/Applications"),
                 URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
                 manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    var suffixes: Set<String> = []
    for root in roots {
        guard let files = manager.enumerator(at: root, includingPropertiesForKeys: nil,
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
        for case let url as URL in files where url.pathExtension.lowercased() == "app" {
            files.skipDescendants()
            guard let info = Bundle(url: url)?.infoDictionary else { continue }
            let documents = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
            let types = ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"].flatMap {
                info[$0] as? [[String: Any]] ?? []
            }
            for document in documents {
                suffixes.formUnion(document["CFBundleTypeExtensions"] as? [String] ?? [])
                for identifier in document["LSItemContentTypes"] as? [String] ?? [] {
                    suffixes.formUnion(UTType(identifier)?.tags[.filenameExtension] ?? [])
                }
            }
            for type in types {
                let tags = type["UTTypeTagSpecification"] as? [String: Any]
                let value = tags?["public.filename-extension"]
                if let entries = value as? [String] { suffixes.formUnion(entries) }
                if let entry = value as? String { suffixes.insert(entry) }
            }
        }
    }
    return Set(suffixes.map(normalizedSuffix).filter(isSuffix))
}

private struct Association: Sendable {
    let type: UTType?
    let current: URL?
    let candidates: [URL]

    init(_ suffix: String) {
        let workspace = NSWorkspace.shared
        type = UTType(filenameExtension: suffix)
        current = type.flatMap { workspace.urlForApplication(toOpen: $0) }
        var urls = type.map { workspace.urlsForApplications(toOpen: $0) } ?? []
        if let current, !urls.contains(current) {
            urls.insert(current, at: 0)
        }
        candidates = urls
    }
}

private enum BrowseMode: String, CaseIterable {
    case suffix = "按后缀"
    case application = "按应用"
}

private enum AssociationFilter: String, CaseIterable {
    case current = "默认打开"
    case compatible = "也可打开"
}

private struct ApplicationEntry: Identifiable {
    let id: URL
    let name: String
    var defaults: [String] = []
    var compatible: [String] = []
}

private struct ManagerView: View {
    @EnvironmentObject private var finderService: FinderService
    @Environment(\.openWindow) private var openWindow
    @AppStorage("interfaceLanguage") private var language = InterfaceLanguage.system
    @State private var showsSettings = false
    @AppStorage("customExtensions") private var storedExtensions = ""
    @State private var query = ""
    @State private var selection: String?
    @State private var associations: [String: Association] = [:]
    @State private var chosenApp: URL?
    @State private var isApplying = false
    @State private var status = ""
    @State private var mode = BrowseMode.suffix
    @State private var filter = AssociationFilter.current
    @State private var selectedApplication: URL?
    @State private var applicationEntries: [ApplicationEntry] = []
    @State private var discovered: Set<String> = []
    @State private var isIndexing = false
    @State private var hasIndexed = false

    private var extensions: [String] {
        Set(builtInExtensions + storedExtensions.split(separator: ",").map(String.init))
            .union(discovered).sorted()
    }

    private var normalizedQuery: String { normalizedSuffix(query) }

    private var visibleExtensions: [String] {
        extensions.filter {
            normalizedQuery.isEmpty || $0.contains(normalizedQuery)
                || associations[$0]?.current.map(appName)?.localizedCaseInsensitiveContains(query) == true
        }
    }

    private var visibleApplications: [ApplicationEntry] {
        applicationEntries.filter {
            normalizedQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                || ($0.defaults + $0.compatible).contains { $0.contains(normalizedQuery) }
        }
    }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 270, idealWidth: 307, maxWidth: 390)
                .disabled(isApplying)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if mode == .suffix, let selection, let association = associations[selection] {
                        suffixDetails(selection, association)
                    } else if mode == .application,
                              let entry = applicationEntries.first(where: { $0.id == selectedApplication }) {
                        applicationDetails(entry)
                    } else if mode == .application {
                        Label(language.text("选择一个应用"), systemImage: "square.dashed")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if !status.isEmpty {
                        Label(status, systemImage: "info.circle")
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: 650, alignment: .topLeading)
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .frame(minWidth: 395, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .frame(minWidth: 720, minHeight: 495)
        .toolbar {
            Button { scanApplications() } label: {
                Label(language.text("刷新"), systemImage: "arrow.clockwise")
            }
            .disabled(isApplying || isIndexing)
            Button { showsSettings = true } label: {
                Label(language.text("设置"), systemImage: "gearshape")
            }
        }
        .sheet(isPresented: $showsSettings) { settings }
        .navigationTitle(language.text("文件关联助手"))
        .onAppear {
            finderService.openManager = { [openWindow] in openWindow(id: "manager") }
            reload()
            openPendingSuffix()
        }
        .onChange(of: finderService.pendingSuffix) { _ in openPendingSuffix() }
        .onChange(of: isApplying) { active in
            if !active { openPendingSuffix() }
        }
        .onChange(of: language) { _ in status = "" }
        .onChange(of: selection) { suffix in
            chosenApp = suffix.flatMap { associations[$0]?.current }
            status = ""
        }
        .onChange(of: selectedApplication) { _ in filter = .current }
        .onChange(of: mode) { newMode in
            query = ""
            status = ""
            if newMode == .application && !hasIndexed { scanApplications() }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label(language.text("设置"), systemImage: "gearshape").font(.title2.bold())
            Picker(language.text("界面语言"), selection: $language) {
                Text(language.text("跟随系统")).tag(InterfaceLanguage.system)
                Text(verbatim: "简体中文").tag(InterfaceLanguage.simplifiedChinese)
                Text(verbatim: "English").tag(InterfaceLanguage.english)
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text(language.text("访达扩展")).font(.headline)
                Text(language.text("启用访达扩展后，在个人主目录内右键单个文件，可直接设置默认打开应用。"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("也可使用「服务 → 设置默认打开应用」。"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(language.text("管理访达扩展…")) {
                    FIFinderSyncController.showExtensionManagementInterface()
                }
                .padding(.top, 4)
            }
            HStack {
                Spacer()
                Button(language.text("完成")) { showsSettings = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 450)
    }

    private func openPendingSuffix() {
        guard !isApplying, let suffix = finderService.pendingSuffix else { return }
        finderService.pendingSuffix = nil
        showsSettings = false
        mode = .suffix
        add(suffix)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Picker(language.text("浏览方式"), selection: $mode) {
                    ForEach(BrowseMode.allCases, id: \.self) { Text(language.text($0.rawValue)).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)

                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(language.text("搜索后缀或应用"), text: $query)
                            .textFieldStyle(.plain)
                            .onSubmit { if mode == .suffix { add(normalizedQuery) } }
                    }
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    if mode == .suffix {
                        Button { add(normalizedQuery) } label: { Image(systemName: "plus") }
                            .help(language.text("添加输入的后缀"))
                            .accessibilityLabel(language.text("添加后缀"))
                        Button(action: chooseFile) { Image(systemName: "doc.badge.plus") }
                            .help(language.text("从文件识别后缀"))
                            .accessibilityLabel(language.text("从文件添加"))
                    }
                }
            }
            .padding(14)

            if mode == .suffix {
                List(visibleExtensions, id: \.self, selection: $selection) { suffix in
                    HStack(spacing: 9) {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        Text("." + suffix).font(.system(.body, design: .monospaced).weight(.medium))
                        Spacer()
                        Text(associations[suffix]?.current.map(appName) ?? "—")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.vertical, 4)
                    .tag(suffix)
                }
            } else {
                List(visibleApplications, selection: $selectedApplication) { entry in
                    HStack(spacing: 9) {
                        applicationIcon(entry.id, size: 26)
                        Text(entry.name).lineLimit(1)
                        Spacer()
                        Text(entry.defaults.count.formatted())
                            .monospacedDigit().foregroundStyle(.secondary)
                            .help(language.text("默认打开的后缀数量"))
                    }
                    .padding(.vertical, 3)
                    .tag(entry.id)
                }
            }
            Divider()
            HStack {
                if isIndexing { ProgressView().controlSize(.small) }
                Text(isIndexing ? language.text("正在读取应用关联…") :
                        mode == .suffix ? language.text("%lld 个后缀", Int64(visibleExtensions.count)) :
                        language.text("%lld 个应用", Int64(visibleApplications.count)))
                Spacer()
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 9)
        }
        .background(.regularMaterial)
    }

    private func suffixDetails(_ suffix: String, _ association: Association) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            banner("." + suffix, subtitle: association.type?.localizedDescription ?? association.type?.identifier,
                   icon: Image(systemName: "doc.text"), monospaced: true)
            VStack(alignment: .leading, spacing: 15) {
                Text(language.text("默认打开应用")).font(.headline)
                HStack(spacing: 11) {
                    if let current = association.current { applicationIcon(current, size: 38) }
                    Text(association.current.map(appName) ?? language.text("未找到默认应用"))
                        .font(.title3.weight(.medium))
                }
                if !association.candidates.isEmpty {
                    Divider()
                    Picker(language.text("更换为"), selection: $chosenApp) {
                        Text(language.text("请选择")).tag(nil as URL?)
                        ForEach(association.candidates, id: \.self) { url in
                            Text(optionName(url, in: association.candidates)).tag(Optional(url))
                        }
                    }
                    .disabled(isApplying)
                    HStack {
                        Button(language.text("设为默认")) { apply(association) }
                            .buttonStyle(.borderedProminent)
                            .disabled(isApplying || isIndexing || chosenApp == nil || chosenApp == association.current)
                        if isApplying { ProgressView().controlSize(.small) }
                    }
                    Text(language.text("共用同一文件类型的后缀会一起更改。"))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(language.text("系统没有为此类型列出可用应用。")).foregroundStyle(.secondary)
                }
            }
            .padding(19)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary) }
        }
    }

    private func applicationDetails(_ entry: ApplicationEntry) -> some View {
        let suffixes = filter == .current ? entry.defaults : entry.compatible
        return VStack(alignment: .leading, spacing: 17) {
            banner(entry.name, subtitle: language.text("%lld 个默认后缀 · %lld 个其他可打开后缀", Int64(entry.defaults.count), Int64(entry.compatible.count)),
                   icon: Image(nsImage: NSWorkspace.shared.icon(forFile: entry.id.path)), monospaced: false)
            Picker(language.text("关联类型"), selection: $filter) {
                ForEach(AssociationFilter.allCases, id: \.self) { Text(language.text($0.rawValue)).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented)
            if suffixes.isEmpty {
                Text(filter == .current ? language.text("此应用当前没有默认打开的后缀。") : language.text("暂无其他可打开的后缀。"))
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 9)], alignment: .leading, spacing: 9) {
                    ForEach(suffixes, id: \.self) { suffix in
                        Button {
                            mode = .suffix
                            selection = suffix
                            chosenApp = associations[suffix]?.current
                        } label: {
                            HStack {
                                Text("." + suffix).font(.system(.callout, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 3)
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(9)
                            .background(.background, in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
                        }
                        .buttonStyle(.plain)
                        .help(language.text("查看 .%@ 的默认应用", suffix))
                    }
                }
            }
        }
    }

    private func banner(_ title: String, subtitle: String?, icon: Image, monospaced: Bool) -> some View {
        HStack(spacing: 16) {
            icon.resizable().scaledToFit().foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .padding(12)
                .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 15))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(.largeTitle, design: monospaced ? .monospaced : .default).weight(.bold))
                    .textSelection(.enabled)
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.white.opacity(0.89)) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 17)
                .fill(LinearGradient(colors: [Color(red: 0.17, green: 0.25, blue: 0.69),
                                              Color(red: 0.26, green: 0.41, blue: 0.88)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private func applicationIcon(_ url: URL, size: CGFloat) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable().scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func rebuildApplications() {
        var entries: [URL: ApplicationEntry] = [:]
        for suffix in extensions {
            guard let association = associations[suffix] else { continue }
            for url in association.candidates {
                if entries[url] == nil {
                    entries[url] = ApplicationEntry(id: url, name: appName(url))
                }
                if association.current == url {
                    entries[url]?.defaults.append(suffix)
                } else {
                    entries[url]?.compatible.append(suffix)
                }
            }
        }
        applicationEntries = entries.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id.path < $1.id.path : order == .orderedAscending
        }
        if !applicationEntries.contains(where: { $0.id == selectedApplication }) {
            selectedApplication = applicationEntries.first(where: { !$0.defaults.isEmpty })?.id
                ?? applicationEntries.first?.id
        }
    }

    private func scanApplications() {
        guard !isIndexing else { return }
        isIndexing = true
        let tracked = Set(extensions)
        Task { @MainActor in
            let (found, indexed) = await Task.detached(priority: .userInitiated) {
                let found = installedExtensions()
                let index = Dictionary(uniqueKeysWithValues: found.union(tracked).map { ($0, Association($0)) })
                return (found, index)
            }.value
            discovered = found
            associations.merge(indexed) { _, fresh in fresh }
            chosenApp = selection.flatMap { associations[$0]?.current }
            hasIndexed = true
            isIndexing = false
            rebuildApplications()
        }
    }

    private func optionName(_ url: URL, in urls: [URL]) -> String {
        let name = appName(url)
        return urls.filter { appName($0) == name }.count > 1 ? "\(name) — \(url.path)" : name
    }

    private func reload() {
        associations = Dictionary(uniqueKeysWithValues: extensions.map { ($0, Association($0)) })
        chosenApp = selection.flatMap { associations[$0]?.current }
        rebuildApplications()
    }

    private func add(_ suffix: String) {
        guard isSuffix(suffix) else {
            status = language.text("请输入一个文件后缀，例如 pdf。")
            return
        }
        if !extensions.contains(suffix) {
            let existing = storedExtensions.split(separator: ",").map(String.init)
            storedExtensions = (existing + [suffix]).joined(separator: ",")
            associations[suffix] = Association(suffix)
            rebuildApplications()
        }
        query = ""
        selection = suffix
        status = ""
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.message = language.text("选择一个文件来识别后缀。")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            add(url.pathExtension.lowercased())
        }
    }

    private func apply(_ association: Association) {
        guard let chosenApp, let type = association.type, let suffix = selection else { return }
        isApplying = true
        status = ""
        NSWorkspace.shared.setDefaultApplication(at: chosenApp, toOpen: type) { error in
            Task { @MainActor in
                isApplying = false
                if let changedType = association.type {
                    for key in extensions where associations[key]?.type == changedType {
                        associations[key] = Association(key)
                    }
                }
                self.chosenApp = selection.flatMap { associations[$0]?.current }
                rebuildApplications()
                if let error {
                    status = language.text("更改失败。%@", error.localizedDescription)
                } else if associations[suffix]?.current == chosenApp {
                    status = language.text(".%@ 的默认应用已设为 %@。", suffix, appName(chosenApp))
                } else {
                    status = language.text("系统已接受更改，但当前默认应用尚未匹配。可点击刷新重新查询。")
                }
            }
        }
    }
}

@main
struct FileAssociationManager: App {
    @NSApplicationDelegateAdaptor(FinderService.self) private var finderService
    @AppStorage("interfaceLanguage") private var language = InterfaceLanguage.system
    var body: some Scene {
        WindowGroup(language.text("文件关联助手"), id: "manager") {
            ManagerView()
                .environmentObject(finderService)
                .onOpenURL { finderService.handleLink($0) }
        }
        .defaultSize(width: 890, height: 590)
    }
}

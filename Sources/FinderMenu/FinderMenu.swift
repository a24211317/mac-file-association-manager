import AppKit
import Darwin
import FinderSync
import OSLog

@objc(AssociationFinderExtension)
final class AssociationFinderExtension: FIFinderSync {
    override init() {
        super.init()
        guard let homePath = getpwuid(getuid())?.pointee.pw_dir else { return }
        FIFinderSyncController.default().directoryURLs = [
            URL(fileURLWithPath: String(cString: homePath), isDirectory: true)
        ]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems, selectedSuffix() != nil else { return nil }

        let menu = NSMenu()
        let item = NSMenuItem(title: NSLocalizedString("Set Default Opening App", comment: ""),
                              action: #selector(openManager(_:)), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    private func selectedSuffix() -> String? {
        guard let files = FIFinderSyncController.default().selectedItemURLs(), files.count == 1,
              let file = files.first, !file.hasDirectoryPath,
              (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { return nil }
        let suffix = file.pathExtension.lowercased()
        return suffix.wholeMatch(of: /[a-z0-9][a-z0-9_+-]{0,63}/) == nil ? nil : suffix
    }

    @objc private func openManager(_ item: NSMenuItem) {
        guard let suffix = selectedSuffix() else { return }
        var link = URLComponents()
        link.scheme = "local-file-associations"
        link.host = "extension"
        link.queryItems = [URLQueryItem(name: "suffix", value: suffix)]
        guard let url = link.url else { return }
        let manager = Bundle.main.bundleURL
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        NSWorkspace.shared.open([url], withApplicationAt: manager, configuration: .init()) { _, error in
            if let error {
                Logger(subsystem: "local.codex.file-association-manager", category: "Finder")
                    .error("Could not open the association manager: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

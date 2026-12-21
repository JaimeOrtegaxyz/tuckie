import AppKit

/// "Check for Updates…": one request to GitHub, only when the menu item is clicked.
///
/// No updater framework and no background checks. tuckie stays asleep while tucked,
/// and a new version is a download away from the release page.
enum UpdateCheck {
    private static let latestRelease = URL(string: "https://api.github.com/repos/JaimeOrtegaxyz/tuckie/releases/latest")!
    private static let releasesPage = URL(string: "https://github.com/JaimeOrtegaxyz/tuckie/releases")!

    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func run() {
        var request = URLRequest(url: latestRelease, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: request) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let release = ok ? data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) } : nil
            DispatchQueue.main.async { present(release) }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    private static func present(_ release: Release?) {
        let alert = NSAlert()
        let current = currentVersion
        var link: URL?

        if let release {
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if isNewer(latest, than: current) {
                alert.messageText = "tuckie \(latest) is out"
                alert.informativeText = "You have \(current)."
                alert.addButton(withTitle: "Download")
                alert.addButton(withTitle: "Later")
                link = release.html_url
            } else {
                alert.messageText = "You're up to date"
                alert.informativeText = "tuckie \(current) is the latest version."
                alert.addButton(withTitle: "OK")
            }
        } else {
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = "GitHub didn't answer. You have tuckie \(current)."
            alert.addButton(withTitle: "Open Releases Page")
            alert.addButton(withTitle: "Cancel")
            link = releasesPage
        }

        // tuckie has no Dock icon, so the alert would open behind whatever is in front.
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, let link {
            NSWorkspace.shared.open(link)
        }
    }

    /// Numeric, part by part: 1.10 is newer than 1.9, and 1.3 equals 1.3.0.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

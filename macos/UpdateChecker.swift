// Checks GitHub for a newer Ligatures release and offers to download it.
// Automatic checks (on launch) stay silent unless an update exists and the user hasn't skipped it;
// manual checks (Help > Check for Updates…) always report back.

import Cocoa

final class UpdateChecker {
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/khanh-ly/ligatures/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/khanh-ly/ligatures/releases")!
    private let skippedKey = "SkippedUpdateVersion"

    /// Where dialogs attach as sheets; falls back to a standalone alert when there's no window.
    var window: () -> NSWindow? = { nil }
    /// Opens a URL outside the app (only http/https are allowed through).
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var log: (String) -> Void = { _ in }

    private var checking = false

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    struct Release {
        let version: String
        let page: URL
        let download: URL
        let notes: String
    }

    func check(manual: Bool) {
        guard !checking else { return }
        checking = true
        var request = URLRequest(url: UpdateChecker.latestReleaseAPI, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ligatures/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: Result<Release, Error> = Result {
                if let error { throw error }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data else {
                    throw FMError(message: "GitHub answered with status \((response as? HTTPURLResponse)?.statusCode ?? 0).")
                }
                return try UpdateChecker.parse(data)
            }
            DispatchQueue.main.async {
                self.checking = false
                self.handle(result, manual: manual)
            }
        }.resume()
    }

    private func handle(_ result: Result<Release, Error>, manual: Bool) {
        switch result {
        case .failure(let error):
            log("Update check failed: \((error as? FMError)?.message ?? error.localizedDescription)")
            if manual {
                show(title: "Couldn't check for updates",
                     text: "Make sure you're connected to the internet and try again.\n\n\((error as? FMError)?.message ?? error.localizedDescription)",
                     buttons: ["OK"]) { _ in }
            }
        case .success(let release):
            let newer = UpdateChecker.isVersion(release.version, newerThan: currentVersion)
            log("Update check: latest \(release.version), installed \(currentVersion)\(newer ? " — update available" : "")")
            if newer {
                if !manual, UserDefaults.standard.string(forKey: skippedKey) == release.version { return }
                offer(release)
            } else if manual {
                show(title: "You're up to date",
                     text: "Ligatures \(currentVersion) is the latest version.", buttons: ["OK"]) { _ in }
            }
        }
    }

    private func offer(_ release: Release) {
        var text = "Ligatures \(release.version) is available. You have \(currentVersion)."
        if !release.notes.isEmpty { text += "\n\nWhat's new:\n" + release.notes }
        text += "\n\nDownload the new version, unzip it and replace Ligatures in your Applications folder. Your installed fonts and favorites are kept."
        show(title: "A new version of Ligatures is available", text: text,
             buttons: ["Download", "Later", "Skip This Version"]) { choice in
            switch choice {
            case .alertFirstButtonReturn:
                UserDefaults.standard.removeObject(forKey: self.skippedKey)
                self.open(release.download)
            case .alertThirdButtonReturn:
                UserDefaults.standard.set(release.version, forKey: self.skippedKey)
            default:
                break
            }
        }
    }

    private func show(title: String, text: String, buttons: [String], completion: @escaping (NSApplication.ModalResponse) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        if let window = window(), window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    // MARK: - Parsing

    static func parse(_ data: Data) throws -> Release {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw FMError(message: "Unexpected response from GitHub.")
        }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage
        let zip = (json["assets"] as? [[String: Any]] ?? [])
            .first { ($0["name"] as? String)?.lowercased() == "ligatures.zip" }?["browser_download_url"] as? String
        return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")), page: page,
                       download: zip.flatMap(URL.init(string:)) ?? page, notes: summary(json["body"] as? String ?? ""))
    }

    /// The bullet points under "What's new" in the release notes, as plain text (at most five).
    static func summary(_ markdown: String) -> String {
        var inSection = false, bullets: [String] = []
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { inSection = line.lowercased().contains("what's new"); continue }
            guard inSection, line.hasPrefix("- ") || line.hasPrefix("* ") else { continue }
            let plain = String(line.dropFirst(2))
                .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            bullets.append("• " + plain)
            if bullets.count == 5 { break }
        }
        return bullets.joined(separator: "\n")
    }

    /// Compares dotted versions numerically: 1.10.0 is newer than 1.9.2, and 1.1 equals 1.1.0.
    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        func parts(_ v: String) -> [Int] { v.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

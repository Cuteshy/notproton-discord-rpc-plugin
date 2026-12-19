import AppKit
import CryptoKit
import SwiftUI

struct RPCConfig: Equatable {
    var mode: String = "auto"
    var artwork: String = "cover"
    var subtitle: String = "Steam via NotProton"
    var socketDir: String = ""
    var clientId: String = ""
    var smallImage: String = ""
    var largeImageOverride: String = ""
    var smallText: String = ""
    var largeText: String = "Steam via CrossOver"
    var largeTextCleared: Bool = false
    var fallbackDelay: Int = 3
    var showTimer: Bool = true

    static let defaultTemplate = """
    # Global configuration for NotProton Discord Rich Presence.
    # Changes take effect on the next game launch (no Steam restart needed).
    # Per-game Steam UI options and Launch Options (DISCORD_RPC_*) always override these settings.

    # Presence mode: auto, fallback, or native_only
    mode = auto

    # Artwork style: cover (600x900), header, hero, logo, or icon
    artwork = cover

    # Subtitle shown under the game name. Leave empty (subtitle =) to hide it.
    subtitle = Steam via NotProton

    # Optional custom directory for discord-ipc-0
    # socket_dir =

    # Optional custom Discord Application ID for fallback presence
    # client_id =

    # Optional small badge image (URL or Discord asset key). Leave empty for no badge.
    # Recommended: 512x512 px square PNG (1:1), centered with ~15-20% padding (Discord crops to a circle).
    small_image =

    # Optional custom large artwork override (URL or Discord asset key). Leave empty for auto Steam art.
    large_image_override =

    # --- Power-user options ---

    # Optional hover text for small_image / large_image (leave large_text = empty to hide)
    # small_text =
    # large_text = Steam via CrossOver

    # Seconds to wait for native game RPC before falling back in auto mode (0-60)
    # fallback_delay = 3

    # Set to false to hide the elapsed playtime timer
    # show_timer = true
    """
}

/// Ports user settings from an old `config.conf` into the latest template.
///
/// This is the single source of truth for config porting. `install.sh` calls it
/// through the app's `--port-config` CLI, and the app's update flow calls it
/// directly. The Python fallback in `install.sh` must stay behavior-compatible;
/// `tests/test_config_port.py` checks the contract.
enum ConfigPorting {
    /// Parse `key = value` lines. Later duplicates win.
    static func parseValues(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") { continue }
            guard let equalsIndex = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<equalsIndex].trimmingCharacters(in: .whitespaces)
            var value = trimmed[trimmed.index(after: equalsIndex)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty { values[key] = value }
        }
        return values
    }

    /// Matches the Python regex `^\s*(?:#\s*)?([a-zA-Z0-9_]+)\s*=`.
    private static func declaredKey(in line: String) -> String? {
        func isKeyCharacter(_ character: Character) -> Bool {
            character.isASCII && (character.isLetter || character.isNumber || character == "_")
        }

        var rest = Substring(line)
        rest = rest.drop(while: { $0.isWhitespace })
        if rest.first == "#" {
            rest = rest.dropFirst()
            rest = rest.drop(while: { $0.isWhitespace })
        }
        var key = ""
        for character in rest {
            guard isKeyCharacter(character) else { break }
            key.append(character)
        }
        guard !key.isEmpty else { return nil }
        rest = rest.dropFirst(key.count)
        rest = rest.drop(while: { $0.isWhitespace })
        guard rest.first == "=" else { return nil }
        return key
    }

    /// Replace template keys with old values, leaving every other line verbatim.
    static func render(template: String, values: [String: String]) -> String {
        var output = ""
        var index = template.startIndex
        while index < template.endIndex {
            let newline = template[index...].firstIndex(of: "\n")
            let lineEnd = newline ?? template.endIndex
            let line = String(template[index..<lineEnd])
            if let key = declaredKey(in: line), let value = values[key] {
                output += value.isEmpty ? "\(key) =\n" : "\(key) = \(value)\n"
            } else {
                output += line
                if newline != nil { output += "\n" }
            }
            index = newline.map { template.index(after: $0) } ?? template.endIndex
        }
        return output
    }

    /// Render to a sibling temp file and atomically move it into place.
    /// On failure the destination is left untouched.
    static func port(old: URL, template: URL, output: URL) throws {
        let oldText = String(decoding: try Data(contentsOf: old), as: UTF8.self)
        let templateText = String(decoding: try Data(contentsOf: template), as: UTF8.self)
        let rendered = render(template: templateText, values: parseValues(oldText))
        try writeAtomically(rendered, to: output)
    }

    static func writeAtomically(_ text: String, to url: URL) throws {
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: temp) }
        try Data(text.utf8).write(to: temp)
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: temp)
        } else {
            try manager.moveItem(at: temp, to: url)
        }
    }

    static func runCLI(old: String, template: String, output: String) -> Int32 {
        do {
            try port(
                old: URL(fileURLWithPath: old),
                template: URL(fileURLWithPath: template),
                output: URL(fileURLWithPath: output)
            )
            return 0
        } catch {
            let message = "port-config: \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(message.utf8))
            return 1
        }
    }
}

enum DiscardAction { case reset, reload }

final class ConfigStore: ObservableObject {
    @Published var config = RPCConfig()
    @Published var savedConfig = RPCConfig()
    @Published var statusMessage: String = ""
    @Published var selectedTab: Int = 0
    @Published var hoveringLarge: Bool = false
    @Published var hoveringSmall: Bool = false
    @Published var isUpdatingPlugin: Bool = false
    @Published var pluginInstalled: Bool = false
    @Published var pendingDiscard: DiscardAction?

    let pluginsDir: URL
    let configURL: URL
    private var pluginDirURL: URL { pluginsDir.appendingPathComponent("discord-rpc") }
    private var descriptorURL: URL { pluginsDir.appendingPathComponent("discord-rpc.conf") }

    var hasUnsavedChanges: Bool {
        config != savedConfig
    }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.pluginsDir = support.appendingPathComponent("notproton/plugins")
        self.configURL = pluginsDir.appendingPathComponent("discord-rpc/config.conf")
        refreshInstallState()
        load()
    }

    func refreshInstallState() {
        let fm = FileManager.default
        pluginInstalled = fm.fileExists(atPath: descriptorURL.path)
            && fm.fileExists(atPath: pluginDirURL.appendingPathComponent("discord_bridge.dylib").path)
            && fm.fileExists(atPath: pluginDirURL.appendingPathComponent("notproton-discord.exe").path)
    }

    func load() {
        var cfg = RPCConfig()
        refreshInstallState()
        guard let text = try? String(contentsOf: configURL, encoding: .utf8) else {
            self.config = cfg
            self.statusMessage = "Using defaults (config.conf will be created on Save)"
            return
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") { continue }
            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<eqIdx].trimmingCharacters(in: .whitespaces)
            var val = trimmed[trimmed.index(after: eqIdx)...].trimmingCharacters(in: .whitespaces)
            if val.count >= 2 && ((val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'"))) {
                val = String(val.dropFirst().dropLast())
            }

            switch key {
            case "mode":
                if ["auto", "fallback", "native_only"].contains(val) { cfg.mode = val }
                else if val == "instant" { cfg.mode = "fallback" }
            case "artwork", "art":
                if ["cover", "header", "hero", "logo", "icon"].contains(val) { cfg.artwork = val }
            case "subtitle", "state":
                cfg.subtitle = val
            case "socket_dir":
                cfg.socketDir = val
            case "client_id":
                cfg.clientId = val
            case "small_image":
                cfg.smallImage = val
            case "large_image_override":
                cfg.largeImageOverride = val
            case "small_text":
                cfg.smallText = val
            case "large_text":
                cfg.largeText = val
                cfg.largeTextCleared = val.isEmpty
            case "fallback_delay", "wait_sec":
                if let n = Int(val), (0...60).contains(n) { cfg.fallbackDelay = n }
            case "show_timer":
                cfg.showTimer = (val != "0" && val.lowercased() != "false")
            default:
                break
            }
        }

        self.config = cfg
        self.savedConfig = cfg
        self.statusMessage = "Loaded \(configURL.path)"
    }

    func save() {
        let dir = configURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let rendered = renderConfig(config)
            try rendered.write(to: configURL, atomically: true, encoding: .utf8)
            savedConfig = config
            statusMessage = "Saved to config.conf (applies on next game launch)"
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    func resetToDefaults() {
        config = RPCConfig()
        statusMessage = "Reset to defaults (click Save to write)"
    }

    func updatePluginFromGitHub(force: Bool = false) {
        guard !isUpdatingPlugin else { return }
        isUpdatingPlugin = true
        let installing = !pluginInstalled
        statusMessage = "Checking GitHub for latest release…"

        Task {
            do {
                // Persist pending edits before config.conf is ported or replaced.
                await MainActor.run {
                    if self.hasUnsavedChanges { self.save() }
                }

                let apiURL = URL(string: "https://api.github.com/repos/DevTheCoder-py/notproton-discord-rpc-plugin/releases/latest")!
                var req = URLRequest(url: apiURL)
                req.setValue("NotProtonRPCConfig/1.0", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                    throw NSError(domain: "Update", code: 1, userInfo: [NSLocalizedDescriptionKey: "GitHub API returned an error"])
                }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tagName = json["tag_name"] as? String,
                      let assets = json["assets"] as? [[String: Any]],
                      let zipAsset = assets.first(where: { ($0["name"] as? String) == "notproton-discord-rpc-plugin.zip" }),
                      let dlStr = zipAsset["browser_download_url"] as? String,
                      let dlURL = URL(string: dlStr) else {
                    throw NSError(domain: "Update", code: 2, userInfo: [NSLocalizedDescriptionKey: "Release zip not found"])
                }

                // Fetch the release checksums so we can skip an unnecessary download
                // when the installed plugin already matches the latest release.
                var checksums: [String: String] = [:]
                if let sumsAsset = assets.first(where: { ($0["name"] as? String) == "SHA256SUMS.txt" }),
                   let sumsStr = sumsAsset["browser_download_url"] as? String,
                   let sumsURL = URL(string: sumsStr),
                   let result = try? await URLSession.shared.data(from: sumsURL),
                   let http = result.1 as? HTTPURLResponse, http.statusCode == 200,
                   let sumsText = String(data: result.0, encoding: .utf8) {
                    checksums = Self.parseChecksums(sumsText)
                }

                if !force, Self.installedPluginMatches(checksums, pluginsDir: pluginsDir, tag: tagName) {
                    await MainActor.run {
                        self.isUpdatingPlugin = false
                        self.statusMessage = "Already up to date (\(tagName)) — installed binaries match release checksums"
                    }
                    return
                }

                await MainActor.run {
                    self.statusMessage = installing ? "Installing \(tagName)…" : "Downloading \(tagName)…"
                }

                let (zipTmpURL, _) = try await URLSession.shared.download(from: dlURL)

                // Verify the archive itself before extracting, when a checksum is published.
                if let expectedZip = checksums["notproton-discord-rpc-plugin.zip"],
                   let actualZip = Self.sha256Hex(of: zipTmpURL),
                   actualZip != expectedZip {
                    throw NSError(domain: "Update", code: 5, userInfo: [NSLocalizedDescriptionKey: "Checksum mismatch for release archive"])
                }

                let fm = FileManager.default
                let workDir = fm.temporaryDirectory.appendingPathComponent("np-rpc-update-\(UUID().uuidString)")
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: workDir) }

                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = ["-xk", zipTmpURL.path, workDir.path]
                try ditto.run()
                ditto.waitUntilExit()
                guard ditto.terminationStatus == 0 else {
                    throw NSError(domain: "Update", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to extract release archive"])
                }

                let srcConf = workDir.appendingPathComponent("discord-rpc.conf")
                let srcDylib = workDir.appendingPathComponent("discord-rpc/discord_bridge.dylib")
                let srcExe = workDir.appendingPathComponent("discord-rpc/notproton-discord.exe")
                let srcTemplate = workDir.appendingPathComponent("discord-rpc/config.conf")
                guard fm.fileExists(atPath: srcConf.path),
                      fm.fileExists(atPath: srcDylib.path),
                      fm.fileExists(atPath: srcExe.path) else {
                    throw NSError(domain: "Update", code: 4, userInfo: [NSLocalizedDescriptionKey: "Archive missing expected plugin files"])
                }

                // Verify the extracted binaries before touching the live install.
                for (name, url) in [("discord_bridge.dylib", srcDylib), ("notproton-discord.exe", srcExe)] {
                    if let expected = checksums[name] {
                        guard let actual = Self.sha256Hex(of: url), actual == expected else {
                            throw NSError(domain: "Update", code: 5, userInfo: [NSLocalizedDescriptionKey: "Checksum mismatch for \(name)"])
                        }
                    }
                }

                try fm.createDirectory(at: pluginsDir, withIntermediateDirectories: true)

                let destSubdir = pluginsDir.appendingPathComponent("discord-rpc")
                let destConf = destSubdir.appendingPathComponent("config.conf")
                let destDescriptor = pluginsDir.appendingPathComponent("discord-rpc.conf")

                // Build the new install next to the existing one so the final swap happens
                // on the same volume and the live files stay untouched until everything is ready.
                let stagingRoot = pluginsDir.appendingPathComponent(".np-rpc-staging-\(UUID().uuidString)")
                let backupRoot = pluginsDir.appendingPathComponent(".np-rpc-backup-\(UUID().uuidString)")
                try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: stagingRoot) }

                let stagedSubdir = stagingRoot.appendingPathComponent("discord-rpc")
                try fm.createDirectory(at: stagedSubdir, withIntermediateDirectories: true)
                let stagedDylib = stagedSubdir.appendingPathComponent("discord_bridge.dylib")
                let stagedExe = stagedSubdir.appendingPathComponent("notproton-discord.exe")
                let stagedConf = stagedSubdir.appendingPathComponent("config.conf")
                let stagedDescriptor = stagingRoot.appendingPathComponent("discord-rpc.conf")
                try fm.copyItem(at: srcDylib, to: stagedDylib)
                try fm.copyItem(at: srcExe, to: stagedExe)
                try fm.copyItem(at: srcConf, to: stagedDescriptor)
                try tagName.write(to: stagedSubdir.appendingPathComponent(".release-tag"),
                                  atomically: true, encoding: .utf8)

                // Port existing settings into the latest template (or create it on fresh install).
                var configNote = "config.conf preserved"
                if fm.fileExists(atPath: srcTemplate.path) {
                    if fm.fileExists(atPath: destConf.path) {
                        do {
                            try ConfigPorting.port(old: destConf, template: srcTemplate, output: stagedConf)
                            configNote = "config.conf ported"
                        } catch {
                            try fm.copyItem(at: destConf, to: stagedConf)
                            configNote = "config.conf preserved (port failed)"
                        }
                    } else {
                        try fm.copyItem(at: srcTemplate, to: stagedConf)
                        configNote = "config.conf created"
                    }
                } else if fm.fileExists(atPath: destConf.path) {
                    try fm.copyItem(at: destConf, to: stagedConf)
                }

                // Clear Gatekeeper quarantine from downloaded files before they go live.
                let xattr = Process()
                xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                xattr.arguments = ["-dr", "com.apple.quarantine", stagingRoot.path]
                try? xattr.run()
                xattr.waitUntilExit()

                // Swap staged files into place, keeping backups so any failure restores the old install.
                try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: backupRoot) }

                var movedOldPlugin = false
                var movedOldDescriptor = false
                var installedNewPlugin = false
                var installedNewDescriptor = false
                func rollback() {
                    if installedNewDescriptor { try? fm.removeItem(at: destDescriptor) }
                    if installedNewPlugin { try? fm.removeItem(at: destSubdir) }
                    if movedOldDescriptor {
                        try? fm.moveItem(at: backupRoot.appendingPathComponent("discord-rpc.conf"), to: destDescriptor)
                    }
                    if movedOldPlugin {
                        try? fm.moveItem(at: backupRoot.appendingPathComponent("discord-rpc"), to: destSubdir)
                    }
                }
                do {
                    if fm.fileExists(atPath: destSubdir.path) {
                        try fm.moveItem(at: destSubdir, to: backupRoot.appendingPathComponent("discord-rpc"))
                        movedOldPlugin = true
                    }
                    if fm.fileExists(atPath: destDescriptor.path) {
                        try fm.moveItem(at: destDescriptor, to: backupRoot.appendingPathComponent("discord-rpc.conf"))
                        movedOldDescriptor = true
                    }
                    try fm.moveItem(at: stagedSubdir, to: destSubdir)
                    installedNewPlugin = true
                    try fm.moveItem(at: stagedDescriptor, to: destDescriptor)
                    installedNewDescriptor = true
                } catch {
                    rollback()
                    throw error
                }

                let configSummary = configNote
                await MainActor.run {
                    self.isUpdatingPlugin = false
                    self.load()
                    self.refreshInstallState()
                    self.statusMessage = installing
                        ? "Installed plugin \(tagName) (\(configSummary))"
                        : "Updated plugin binaries to \(tagName) (\(configSummary))"
                }
            } catch {
                await MainActor.run {
                    self.isUpdatingPlugin = false
                    self.statusMessage = "Update failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Parse `shasum -a 256` output ("<hex>  <path>") into basename → lowercase hash.
    private static func parseChecksums(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2, parts[0].count == 64 else { continue }
            guard let name = parts[parts.count - 1].components(separatedBy: "/").last, !name.isEmpty else { continue }
            out[name] = parts[0].lowercased()
        }
        return out
    }

    private static func sha256Hex(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// True only when the plugin is fully installed and every published binary
    /// checksum has a matching installed file.
    ///
    /// The checksum file only covers the binaries, so the release tag written at
    /// install time is checked too. That way a release which only changes the
    /// descriptor or config template is still applied.
    private static func installedPluginMatches(_ checksums: [String: String], pluginsDir: URL, tag: String) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pluginsDir.appendingPathComponent("discord-rpc.conf").path) else { return false }
        let dir = pluginsDir.appendingPathComponent("discord-rpc")
        let binaries = ["discord_bridge.dylib", "notproton-discord.exe"]
        guard !checksums.isEmpty else { return false }
        for name in binaries {
            guard let expected = checksums[name],
                  let actual = sha256Hex(of: dir.appendingPathComponent(name)),
                  actual == expected else { return false }
        }
        guard let installed = try? String(contentsOf: dir.appendingPathComponent(".release-tag"), encoding: .utf8),
              installed.trimmingCharacters(in: .whitespacesAndNewlines) == tag else { return false }
        return true
    }

    private func renderConfig(_ cfg: RPCConfig) -> String {
        let largeTextLine: String = {
            if cfg.largeTextCleared || cfg.largeText.isEmpty {
                return "large_text ="
            } else if cfg.largeText == "Steam via CrossOver" {
                return "# large_text = Steam via CrossOver"
            } else {
                return "large_text = \(cfg.largeText)"
            }
        }()

        return """
        # Global configuration for NotProton Discord Rich Presence.
        # Changes take effect on the next game launch (no Steam restart needed).
        # Per-game Steam UI options and Launch Options (DISCORD_RPC_*) always override these settings.

        # Presence mode: auto, fallback, or native_only
        mode = \(cfg.mode)

        # Artwork style: cover (600x900), header, hero, logo, or icon
        artwork = \(cfg.artwork)

        # Subtitle shown under the game name. Leave empty (subtitle =) to hide it.
        subtitle =\(cfg.subtitle.isEmpty ? "" : " \(cfg.subtitle)")

        # Optional custom directory for discord-ipc-0
        \(cfg.socketDir.isEmpty ? "# socket_dir =" : "socket_dir = \(cfg.socketDir)")

        # Optional custom Discord Application ID for fallback presence
        \(cfg.clientId.isEmpty ? "# client_id =" : "client_id = \(cfg.clientId)")

        # Optional small badge image (URL or Discord asset key). Leave empty for no badge.
        # Recommended: 512x512 px square PNG (1:1), centered with ~15-20% padding (Discord crops to a circle).
        small_image =\(cfg.smallImage.isEmpty ? "" : " \(cfg.smallImage)")

        # Optional custom large artwork override (URL or Discord asset key). Leave empty for auto Steam art.
        large_image_override =\(cfg.largeImageOverride.isEmpty ? "" : " \(cfg.largeImageOverride)")

        # --- Power-user options ---

        # Optional hover text for small_image / large_image (leave large_text = empty to hide)
        \(cfg.smallText.isEmpty ? "# small_text =" : "small_text = \(cfg.smallText)")
        \(largeTextLine)

        # Seconds to wait for native game RPC before falling back in auto mode (0-60)
        \(cfg.fallbackDelay == 3 ? "# fallback_delay = 3" : "fallback_delay = \(cfg.fallbackDelay)")

        # Set to false to hide the elapsed playtime timer
        \(cfg.showTimer ? "# show_timer = true" : "show_timer = false")
        """
    }
}

struct DiscordPreviewCard: View {
    @ObservedObject var store: ConfigStore
    private var config: RPCConfig { store.config }

    private let discordCardBg = Color(red: 0x2B / 255.0, green: 0x2D / 255.0, blue: 0x31 / 255.0)
    private let discordInnerBg = Color(red: 0x1E / 255.0, green: 0x1F / 255.0, blue: 0x22 / 255.0)
    private let discordGreen = Color(red: 0x23 / 255.0, green: 0xA5 / 255.0, blue: 0x5A / 255.0)

    private var effectiveLargeText: String {
        if config.largeTextCleared || config.largeText.isEmpty { return "" }
        return config.largeText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Live Discord Preview")
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Playing")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white.opacity(0.6))
                }

                HStack(alignment: .center, spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        largeArtworkView
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .onHover { store.hoveringLarge = $0 }
                            .help(effectiveLargeText)

                        if !config.smallImage.trimmingCharacters(in: .whitespaces).isEmpty {
                            smallBadgeView
                                .frame(width: 24, height: 24)
                                .clipShape(Circle())
                                .overlay(
                                    Circle()
                                        .stroke(discordCardBg, lineWidth: 3)
                                )
                                .offset(x: 5, y: 5)
                                .onHover { store.hoveringSmall = $0 }
                                .help(config.smallText)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Rain World")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        if !config.subtitle.isEmpty {
                            Text(config.subtitle)
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.85))
                                .lineLimit(1)
                        }

                        if config.showTimer {
                            HStack(spacing: 4) {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.system(size: 11))
                                Text("0:38")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                            }
                            .foregroundColor(discordGreen)
                            .padding(.top, 1)
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(14)
            .background(discordCardBg)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            )

            // Hover tooltip readout so users can preview large_text / small_text directly
            Group {
                if store.hoveringSmall && !config.smallText.isEmpty {
                    Label("Badge tooltip: \"\(config.smallText)\"", systemImage: "bubble.left.fill")
                } else if store.hoveringLarge && !effectiveLargeText.isEmpty {
                    Label("Artwork tooltip: \"\(effectiveLargeText)\"", systemImage: "bubble.left.fill")
                } else {
                    Label(previewStatusNote, systemImage: "info.circle")
                }
            }
            .font(.caption)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()
        }
        .padding(16)
        .background(discordInnerBg.opacity(0.45))
    }

    private var previewStatusNote: String {
        if config.mode == "native_only" {
            return "native_only mode: fallback card is disabled; only native game RPC is relayed."
        }
        return "Fallback mode preview (style: \(config.artwork)). Hover artwork/badge to inspect tooltips."
    }

    private var sampleSteamArtworkURL: URL? {
        switch config.artwork {
        case "header":
            return URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/312520/header.jpg")
        case "hero":
            return URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/312520/library_hero.jpg")
        case "logo":
            return URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/312520/logo.png")
        case "icon":
            return URL(string: "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/312520/5854494b840a18a660a495d6259d562b51f21240.jpg")
        default:
            return URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/312520/library_600x900.jpg")
        }
    }

    @ViewBuilder
    private var largeArtworkView: some View {
        let overrideStr = config.largeImageOverride.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: overrideStr), overrideStr.hasPrefix("http") {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    fallbackArtPlaceholder(label: "URL Error", icon: "exclamationmark.triangle")
                default:
                    fallbackArtPlaceholder(label: "Loading…", icon: "photo")
                }
            }
            .id(url)
        } else if !overrideStr.isEmpty {
            fallbackArtPlaceholder(label: overrideStr, icon: "key.fill")
        } else if let sampleURL = sampleSteamArtworkURL {
            AsyncImage(url: sampleURL) { phase in
                switch phase {
                case .success(let image):
                    if config.artwork == "logo" {
                        ZStack {
                            Color.black.opacity(0.6)
                            image.resizable().scaledToFit().padding(4)
                        }
                    } else {
                        image.resizable().scaledToFill()
                    }
                default:
                    fallbackArtPlaceholder(label: config.artwork.uppercased(), icon: "photo.artframe")
                }
            }
            .id(sampleURL)
        }
    }

    @ViewBuilder
    private var smallBadgeView: some View {
        let smallStr = config.smallImage.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: smallStr), smallStr.hasPrefix("http") {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    ZStack {
                        Color.black
                        Image(systemName: "app.badge")
                            .font(.system(size: 11))
                            .foregroundColor(.white)
                    }
                }
            }
        } else {
            ZStack {
                Color.indigo
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundColor(.white)
            }
        }
    }

    private func fallbackArtPlaceholder(label: String, icon: String) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color.teal.opacity(0.6), Color.indigo.opacity(0.8)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            .foregroundColor(.white)
        }
    }
}

struct ContentView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    Picker("", selection: $store.selectedTab) {
                        Text("General").tag(0)
                        Text("Advanced").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding([.horizontal, .top], 16)
                    .padding(.bottom, 8)

                    if !store.pluginInstalled {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text("Plugin not installed")
                                .font(.caption)
                            Spacer()
                            Button("Install Plugin") {
                                store.updatePluginFromGitHub(force: true)
                            }
                            .disabled(store.isUpdatingPlugin)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }

                    if store.selectedTab == 0 {
                        generalTab
                    } else {
                        advancedTab
                    }
                }
                .frame(minWidth: 360, idealWidth: 400)

                DiscordPreviewCard(store: store)
                    .frame(minWidth: 300, idealWidth: 340)
            }

            Divider()

            HStack(spacing: 10) {
                if store.isUpdatingPlugin {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(store.hasUnsavedChanges ? "Unsaved changes — \(store.statusMessage)" : store.statusMessage)
                    .font(.caption)
                    .foregroundColor(store.hasUnsavedChanges ? .orange : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button(store.pluginInstalled ? "Update Plugin" : "Install Plugin") {
                    store.updatePluginFromGitHub()
                }
                .disabled(store.isUpdatingPlugin)

                Button("Reset Defaults") {
                    if store.hasUnsavedChanges {
                        store.pendingDiscard = .reset
                    } else {
                        store.resetToDefaults()
                    }
                }
                Button("Reload") {
                    if store.hasUnsavedChanges {
                        store.pendingDiscard = .reload
                    } else {
                        store.load()
                    }
                }
                Button("Save Config") {
                    store.save()
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!store.hasUnsavedChanges)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 700, minHeight: 430)
        .alert("Discard unsaved changes?", isPresented: Binding(
            get: { store.pendingDiscard != nil },
            set: { if !$0 { store.pendingDiscard = nil } }
        )) {
            Button("Cancel", role: .cancel) { store.pendingDiscard = nil }
            Button("Discard", role: .destructive) {
                switch store.pendingDiscard {
                case .reset: store.resetToDefaults()
                case .reload: store.load()
                case nil: break
                }
                store.pendingDiscard = nil
            }
        } message: {
            Text("Your edits have not been saved.")
        }
    }

    private var generalTab: some View {
        Form {
            Picker("Presence Mode", selection: $store.config.mode) {
                Text("Auto (Native + Fallback)").tag("auto")
                Text("Fallback Only").tag("fallback")
                Text("Native RPC Only").tag("native_only")
            }

            Picker("Cover Art Style", selection: $store.config.artwork) {
                Text("Box Art (600×900)").tag("cover")
                Text("Store Banner (header)").tag("header")
                Text("Wide Background (hero)").tag("hero")
                Text("Title Logo (logo)").tag("logo")
                Text("Classic Icon (32×32)").tag("icon")
            }

            TextField("Subtitle", text: $store.config.subtitle, prompt: Text("Leave empty to hide"))
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 4) {
                TextField("Small Badge Image", text: $store.config.smallImage, prompt: Text("URL or Discord asset key (square recommended)"))
                    .textFieldStyle(.roundedBorder)
                if !store.config.smallImage.isEmpty {
                    Button {
                        store.config.smallImage = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 4) {
                TextField("Large Image Override", text: $store.config.largeImageOverride, prompt: Text("URL or Discord asset key (blank = Steam art)"))
                    .textFieldStyle(.roundedBorder)
                if !store.config.largeImageOverride.isEmpty {
                    Button {
                        store.config.largeImageOverride = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var advancedTab: some View {
        Form {
            Section("Hover Tooltips") {
                TextField("Small Badge Text", text: $store.config.smallText, prompt: Text("Tooltip when hovering small_image"))
                    .textFieldStyle(.roundedBorder)

                TextField("Large Artwork Text", text: Binding(
                    get: { store.config.largeTextCleared ? "" : store.config.largeText },
                    set: { newValue in
                        store.config.largeText = newValue
                        store.config.largeTextCleared = newValue.isEmpty
                    }
                ), prompt: Text("Steam via CrossOver (empty = hidden)"))
                .textFieldStyle(.roundedBorder)
            }

            Section("Behavior & Steam / IPC") {
                Stepper("Fallback Delay: \(store.config.fallbackDelay)s", value: $store.config.fallbackDelay, in: 0...60)

                Toggle("Show Elapsed Playtime Timer", isOn: $store.config.showTimer)

                TextField("Custom Client ID", text: $store.config.clientId, prompt: Text("Default: 1508914471433928824"))
                    .textFieldStyle(.roundedBorder)

                HStack {
                    TextField("Discord Socket Dir", text: $store.config.socketDir, prompt: Text("Auto-detected ($TMPDIR)"))
                        .textFieldStyle(.roundedBorder)
                    Button("Browse…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            store.config.socketDir = url.path
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct NotProtonRPCConfigApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = ConfigStore()

    var body: some Scene {
        WindowGroup("NotProton Discord RPC Config") {
            ContentView(store: store)
                .preferredColorScheme(.dark)
                .onAppear { appDelegate.store = store }
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: ConfigStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.hasUnsavedChanges else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved changes?"
        alert.informativeText = "Your edits to config.conf have not been saved."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

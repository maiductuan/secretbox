// Core: Keychain storage, the name index and .env collection.
// Uses the same service name, value encoding and index file as secretbox.py.
import Foundation
import Security

let environment = ProcessInfo.processInfo.environment
let service = environment["SECRETBOX_SERVICE"] ?? "secretbox"
let home = URL(fileURLWithPath: environment["SECRETBOX_HOME"] ?? NSHomeDirectory() + "/.secretbox")
let indexFile = home.appendingPathComponent("index.json")  // secret NAMES only, never values

struct SecretError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func matches(_ text: String, _ pattern: String) -> Bool {
    text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
}

func validPath(_ path: String) -> Bool {
    matches(path, "[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*")
}

// MARK: Keychain

private func query(_ name: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service,
     kSecAttrAccount as String: name]
}

private func check(_ status: OSStatus) throws {
    if status == errSecSuccess { return }
    let text = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
    throw SecretError("Keychain error: \(text)")
}

/// Returns nil when there is no such secret.
func readSecret(_ name: String) throws -> String? {
    var q = query(name)
    q[kSecReturnData as String] = true
    var result: AnyObject?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    try check(status)
    guard let stored = result as? Data, let data = Data(base64Encoded: stored),
          let value = String(data: data, encoding: .utf8)
    else { throw SecretError("\(name): unreadable value in the Keychain") }
    return value
}

private func writeKeychain(_ name: String, _ value: String) throws {
    let data = Data(value.utf8).base64EncodedData()
    var item = query(name)
    item[kSecValueData as String] = data
    var status = SecItemAdd(item as CFDictionary, nil)
    if status == errSecDuplicateItem {
        status = SecItemUpdate(query(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    }
    try check(status)
}

// MARK: name index

/// Read and change the name list under a file lock shared with secretbox.py.
private func withIndex(_ change: (inout Set<String>) -> Void) throws {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let lock = open(home.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
    if lock < 0 { throw SecretError("Cannot open the lock file in \(home.path)") }
    defer { close(lock) }
    flock(lock, LOCK_EX)

    var names = Set<String>()
    // A damaged index must fail loudly, not be overwritten with a shorter one.
    if FileManager.default.fileExists(atPath: indexFile.path) {
        names = Set(try JSONDecoder().decode([String].self, from: Data(contentsOf: indexFile)))
    }
    let before = names
    change(&names)
    if names == before { return }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    try encoder.encode(names.sorted()).write(to: indexFile, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexFile.path)
}

func listSecrets() throws -> [String] {
    var result: [String] = []
    try withIndex { result = $0.sorted() }
    return result
}

enum SaveStatus { case new, updated, same }

@discardableResult
func saveSecret(_ name: String, _ value: String) throws -> SaveStatus {
    if !validPath(name) { throw SecretError("Invalid name: \(name) (use letters, digits, . _ - /)") }
    if value.isEmpty { throw SecretError("Empty value, nothing saved") }
    let old = try readSecret(name)
    if old != value { try writeKeychain(name, value) }
    try withIndex { $0.insert(name) }
    return old == value ? .same : old == nil ? .new : .updated
}

func deleteSecret(_ name: String) throws {
    let status = SecItemDelete(query(name) as CFDictionary)
    if status != errSecItemNotFound { try check(status) }
    try withIndex { $0.remove(name) }
}

// MARK: .env files

func parseEnv(_ text: String) -> (values: [String: String], skipped: [String]) {
    var values: [String: String] = [:]
    var skipped: [String] = []
    let quoted = try! NSRegularExpression(pattern: #"^(?:"((?:\\.|[^"\\])*)"|'([^']*)')"#)
    let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    for raw in body.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#") { continue }
        guard let equals = line.firstIndex(of: "=") else { continue }
        let key = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^export\s+"#, with: "", options: .regularExpression)
        if !matches(key, "[A-Za-z_][A-Za-z0-9_]*") { continue }
        var value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") || value.hasPrefix("'") {
            let whole = NSRange(value.startIndex..., in: value)
            guard let m = quoted.firstMatch(in: value, range: whole) else {
                skipped.append(key)  // multi-line values are not supported
                continue
            }
            if let double = Range(m.range(at: 1), in: value) {
                value = String(value[double])
                    .replacingOccurrences(of: #"\\(["\\$])"#, with: "$1", options: .regularExpression)
            } else if let single = Range(m.range(at: 2), in: value) {
                value = String(value[single])
            }
        } else if let comment = value.range(of: #"\s+#"#, options: .regularExpression) {
            value = String(value[..<comment.lowerBound])
        }
        if !value.isEmpty { values[key] = value }
    }
    return (values, skipped)
}

private let skippedFolders: Set = [".git", "node_modules", "venv", ".venv", "dist", "build", "target"]

private func isEnvFile(_ name: String) -> Bool {
    (name == ".env" || name.hasPrefix(".env."))
        && ![".example", ".sample", ".template", ".dist"].contains { name.hasSuffix($0) }
}

private func clean(_ part: String) -> String {
    let result = part.replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "-", options: .regularExpression)
    return result.isEmpty ? "root" : result
}

/// Collects .env files under a folder. `seen` remembers timestamps so only changes are re-read.
final class Collector {
    let root: URL
    let report: (String) -> Void
    private var seen: [String: String] = [:]

    init(root: URL, report: @escaping (String) -> Void) {
        self.root = root
        self.report = report
    }

    func scan() { visit(root, [clean(root.lastPathComponent)]) }

    private func visit(_ folder: URL, _ parts: [String]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)
        else { return }
        var envFiles: [URL] = []
        for entry in entries {
            let name = entry.lastPathComponent
            let info = try? entry.resourceValues(forKeys: Set(keys))
            if info?.isDirectory == true {
                if !skippedFolders.contains(name) { visit(entry, parts + [clean(name)]) }
            } else if isEnvFile(name) {
                envFiles.append(entry)  // symlinked .env files count; symlinked folders are not followed
            }
        }
        if !envFiles.isEmpty {
            collect(envFiles.sorted { $0.lastPathComponent < $1.lastPathComponent }, parts.joined(separator: "/"),
                    folder.path)
        }
    }

    private func collect(_ files: [URL], _ project: String, _ folder: String) {
        let stamp = files.map { file -> String in
            let real = file.resolvingSymlinksInPath().path
            let date = (try? FileManager.default.attributesOfItem(atPath: real))?[.modificationDate] as? Date
            return "\(file.path):\(date?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
        if seen[folder] == stamp { return }

        var values: [String: String] = [:]
        for file in files {  // .env first, .env.local overrides it
            guard let data = try? Data(contentsOf: file) else {
                report("cannot read \(file.path)")
                return
            }
            let parsed = parseEnv(String(decoding: data, as: UTF8.self))
            parsed.skipped.forEach { report("skipped \($0): multi-line values are not supported") }
            values.merge(parsed.values) { _, new in new }
        }
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            let name = "\(project)/\(key)"
            do {
                let status = try saveSecret(name, value)
                if status != .same { report("\(status == .new ? "+" : "~") \(name)") }
            } catch {
                report("error \(name): \(error.localizedDescription)")
            }
        }
        seen[folder] = stamp
    }
}

/// Rescans a folder every few seconds on a background queue.
final class Watcher {
    private let timer: DispatchSourceTimer

    init(folder: String, interval: Int, report: @escaping (String) -> Void) {
        let collector = Collector(root: URL(fileURLWithPath: folder), report: report)
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "secretbox.watch"))
        timer.schedule(deadline: .now(), repeating: .seconds(interval))
        timer.setEventHandler { collector.scan() }
        timer.resume()
    }

    deinit { timer.cancel() }
}

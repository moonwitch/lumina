import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt the first time; returns whether access is granted.
    @discardableResult
    static func requestIfNeeded() -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

enum NSPasteboardString {
    static var current: String { NSPasteboard.general.string(forType: .string) ?? "" }
}

@MainActor
enum Pasteboard {
    static func copy(_ text: String) {
        write { $0.setString(text, forType: .string) }
    }

    /// Replaces the clipboard contents. Writes with `recordInHistory: false` are left out of clipboard history.
    static func write(recordInHistory: Bool = true, _ body: (NSPasteboard) -> Void) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        body(pasteboard)
        if !recordInHistory { ClipboardHistory.shared.ignoreCurrentChange() }
    }

    /// Sends ⌘V to the frontmost app, which needs Accessibility permission.
    static func pasteIntoFrontApp() {
        guard Accessibility.isTrusted else {
            Accessibility.requestIfNeeded()
            HUD.shared.show("Copied — allow Accessibility to paste directly", symbol: "doc.on.clipboard")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            let source = CGEventSource(stateID: .combinedSessionState)
            let vKey = CGKeyCode(kVK_ANSI_V)
            let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cgAnnotatedSessionEventTap)
            up?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }
}

enum Shell {
    /// Starts a process without waiting for it.
    static func launch(_ path: String, _ arguments: [String] = []) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    /// Runs a short command synchronously and returns its trimmed output.
    @discardableResult
    static func run(_ path: String, _ arguments: [String] = []) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// PATH for child processes; GUI apps start with a minimal one that lacks Homebrew.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (env["PATH"] ?? "")
        return env
    }

    /// Runs a command off the main thread. Unless `mergeErrors`, stderr is returned separately.
    static func runAsync(_ path: String, _ arguments: [String] = [], currentDirectory: URL? = nil,
                         mergeErrors: Bool = true) async -> (status: Int32, output: String, errors: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.currentDirectoryURL = currentDirectory
                process.environment = environment
                process.standardInput = FileHandle.nullDevice
                let pipe = Pipe()
                let errorPipe = mergeErrors ? pipe : Pipe()
                process.standardOutput = pipe
                process.standardError = errorPipe
                var errorData = Data()
                if !mergeErrors {
                    errorPipe.fileHandleForReading.readabilityHandler = { handle in
                        let chunk = handle.availableData
                        if chunk.isEmpty { handle.readabilityHandler = nil } else { errorData.append(chunk) }
                    }
                }
                do { try process.run() } catch {
                    continuation.resume(returning: (-1, "", error.localizedDescription))
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                errorPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self),
                                                String(decoding: errorData, as: UTF8.self)))
            }
        }
    }

    /// Runs a CLI tool and returns stdout, throwing its stderr on failure.
    static func tool(_ path: String, _ arguments: [String]) async throws -> String {
        let result = await runAsync(path, arguments, mergeErrors: false)
        guard result.status == 0 else {
            let message = result.errors.trimmingCharacters(in: .whitespacesAndNewlines)
            throw APIError(message.isEmpty ? "\((path as NSString).lastPathComponent) exited with \(result.status)" : message)
        }
        return result.output
    }

    static func findExecutable(_ name: String) -> String? {
        ["/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/"].map { $0 + name }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs AppleScript, showing a HUD on failure.
    @MainActor
    @discardableResult
    static func appleScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "AppleScript failed"
            HUD.shared.show(message, symbol: "exclamationmark.triangle.fill")
            return nil
        }
        return result?.stringValue
    }
}

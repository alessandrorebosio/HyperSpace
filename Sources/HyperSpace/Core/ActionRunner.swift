import AppKit
import os

/// Executes actions on the main thread.
final class ActionRunner {
    private let windowManager: WindowManager
    private let reload: () -> Void
    /// Turns tiling on or off the way the menu bar does: saved in the config.
    private let toggleTiling: () -> Void
    private let overview: WorkspaceOverview
    private let mouseDPI: MouseDPI
    private var children: Set<Process> = []

    init(windowManager: WindowManager, overview: WorkspaceOverview, mouseDPI: MouseDPI,
         reload: @escaping () -> Void, toggleTiling: @escaping () -> Void) {
        self.windowManager = windowManager
        self.overview = overview
        self.mouseDPI = mouseDPI
        self.reload = reload
        self.toggleTiling = toggleTiling
    }

    func run(_ action: Action) {
        switch action {
        case .focus(let dir): windowManager.focus(dir)
        case .swap(let dir): windowManager.swap(dir)
        case .swapMaster: windowManager.swapMaster()
        case .setLayout(let kind): windowManager.setLayout(kind)
        case .adjustRatio(let delta): windowManager.adjustRatio(CGFloat(delta))
        case .toggleFloat: windowManager.toggleFloat()
        case .toggleTiling: toggleTiling()
        case .toggleAccordion: windowManager.toggleAccordion()
        case .retile: windowManager.retile()
        case .focusNextDisplay: windowManager.focusNextDisplay()
        case .moveWorkspaceToNextDisplay: windowManager.moveWorkspaceToNextDisplay()
        case .workspace(let index): windowManager.switchWorkspace(index)
        case .workspaceBackAndForth: windowManager.switchToPreviousWorkspace()
        case .moveToWorkspace(let index): windowManager.moveFocusedWindow(toWorkspace: index)
        case .resize(let width, let delta): windowManager.resizeFocused(width: width, by: delta)
        case .launch(let app): AppLauncher.open(app)
        case .shell(let command): shell(command)
        case .sendKey(let combo): KeyEmitter.post(combo)
        case .reload: reload()
        case .none: break
        case .navigate(let back): Navigation.perform(back: back)
        case .system(let action): action.perform()
        case .media(let key): key.post()
        case .click(let mods): Pointer.click(mods)
        case .scratchpad(let app): windowManager.toggleScratchpad(app: app)
        case .moveToScratchpad(let app): windowManager.moveToScratchpad(app: app)
        case .workspaceOverview: overview.toggle()
        case .dpi(let step): mouseDPI.perform(step)
        }
    }

    private func shell(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardOutput = FileHandle.nullDevice
        // The end of stderr is kept, to say why a command failed: it runs with no terminal.
        let stderr = Pipe()
        let tail = OutputTail()
        let readToEnd = DispatchSemaphore(value: 0)
        process.standardError = stderr
        // Read as it comes, on no thread of ours: a command writing more than the pipe holds
        // would otherwise block.
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard data.isEmpty else { return tail.append(data) }
            handle.readabilityHandler = nil
            readToEnd.signal()
        }
        process.terminationHandler = { [weak self] finished in
            if finished.terminationReason != .exit || finished.terminationStatus != 0 {
                // The last words may still be in the pipe. Not waited for long: a background
                // job of the command can hold stderr open after it ends.
                _ = readToEnd.wait(timeout: .now() + 0.2)
                let how = finished.terminationReason == .exit ? "exit status" : "signal"
                let said = tail.text
                log.error("shell '\(command, privacy: .public)': \(how, privacy: .public) \(finished.terminationStatus)\(said.isEmpty ? "" : ": " + said, privacy: .public)")
            }
            DispatchQueue.main.async { self?.children.remove(finished) }
        }
        do {
            try process.run()
            children.insert(process)
        } catch {
            stderr.fileHandleForReading.readabilityHandler = nil
            log.error("shell failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The last bytes a command wrote, bounded: a chatty command cannot grow it. Appended to on
/// the pipe's reading queue, read on the termination handler's.
final class OutputTail {
    static let limit = 1024
    private let bytes = OSAllocatedUnfairLock(initialState: Data())

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        bytes.withLock { $0 = Self.tail(of: $0 + data) }
    }

    /// The text kept, trimmed, on one line.
    var text: String {
        let data = bytes.withLock { $0 }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " | ")
    }

    /// The last `limit` bytes of `data`.
    static func tail(of data: Data) -> Data {
        data.count > limit ? Data(data.suffix(limit)) : data
    }
}

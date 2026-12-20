import Foundation

/// What to start in a bottle.
public enum LaunchTarget: Sendable, Equatable {
    /// A program from the bottle's library.
    case program(Program)
    /// A file on the Mac: `.exe`, `.msi`, `.bat` or `.lnk`.
    case file(URL, arguments: [String])
    /// A program by its Windows name or path, for example `winecfg` or `C:\app\app.exe`.
    case command(String, arguments: [String])

    var label: String {
        switch self {
        case .program(let program): program.name
        case .file(let url, _): url.lastPathComponent
        case .command(let name, _): name
        }
    }
}

/// The outcome of preparing and starting a launch.
public struct Launch: Sendable {
    public let process: WineProcess
    public let graphics: GraphicsDecision
    /// `nil` when the settings did not ask for DLSS on MetalFX.
    public let dlss: DLSSDecision?
    public let settings: LaunchSettings
    public let environment: [String: String]
    public let arguments: [String]
}

/// Starts programs: resolves the settings layers, picks the graphics backend,
/// readies the bottle for it and runs Wine.
///
/// Both the app and the command-line tool go through here, so a program
/// behaves the same wherever it is started from.
public struct Launcher: Sendable {
    public let bottle: Bottle
    public let engine: Engine

    public init(bottle: Bottle, engine: Engine) {
        self.bottle = bottle
        self.engine = engine
    }

    /// Settings for helper processes (taskkill, wineserver, winetricks). They
    /// must match the running server's synchronisation mode, or Wine refuses
    /// them: "Server is running with WINEMSYNC but this process is not" (B11).
    public static func baseSettings(engine: Engine, bottle: Bottle) -> LaunchSettings {
        let full = LaunchSettings.resolve([engine.defaultSettings, bottle.config.settings])
        return LaunchSettings(sync: full.sync)
    }

    /// The settings a target would run with, lowest layer first:
    /// engine defaults, the bottle, the program, then one-off overrides.
    public func resolvedSettings(for target: LaunchTarget, overrides: LaunchSettings = LaunchSettings()) -> LaunchSettings {
        var layers = [engine.defaultSettings, bottle.config.settings]
        if case .program(let program) = target { layers.append(program.settings) }
        layers.append(overrides)
        return LaunchSettings.resolve(layers)
    }

    /// The backend a target would run on, without starting anything.
    public func graphicsDecision(for target: LaunchTarget, overrides: LaunchSettings = LaunchSettings()) -> GraphicsDecision {
        decide(for: target, settings: resolvedSettings(for: target, overrides: overrides))
    }

    /// Whether a target's DLSS would run on MetalFX, without starting
    /// anything. `nil` when its settings do not ask for DLSS.
    public func dlssDecision(for target: LaunchTarget, overrides: LaunchSettings = LaunchSettings()) -> DLSSDecision? {
        let settings = resolvedSettings(for: target, overrides: overrides)
        return DLSS.decide(requested: settings.dlss, backend: decide(for: target, settings: settings).backend, engine: engine)
    }

    /// Store launchers draw their interface with Chromium, whose GPU process
    /// presents into a window owned by another process. DXMT does not support
    /// that ("cross-process swapchain not supported yet") and wined3d fails to
    /// link Chromium's shaders, so both leave the window black. DXVK works.
    /// Measured with the Steam client on winecx-gptk 4.8.3; see docs/SINOV.md.
    private func decide(for target: LaunchTarget, settings: LaunchSettings) -> GraphicsDecision {
        if (settings.backend ?? .auto) == .auto, Graphics.capabilities(of: engine).dxvk {
            if isStoreLauncher(target) {
                return GraphicsDecision(
                    backend: .dxvk,
                    reason: "Store launchers draw with Chromium, which only renders correctly on DXVK."
                )
            }
            if executables(of: target).contains(where: Self.isChromiumApp) {
                return GraphicsDecision(
                    backend: .dxvk,
                    reason: "Built on Chromium or Electron, which draws a blank window on DXMT and correctly on DXVK."
                )
            }
        }
        return Graphics.decide(requested: settings.backend, engine: engine, executables: executables(of: target))
    }

    public func launch(
        _ target: LaunchTarget,
        overrides: LaunchSettings = LaunchSettings(),
        wait: Bool = true
    ) async throws -> Launch {
        // Old logs go before a new one starts, watcher or not.
        LogLimit.enforce(in: bottle.logs)
        // An isolated bottle cannot read the Mac's folders, so a file from
        // outside (an installer in Downloads, say) is copied in and run from there.
        var target = target
        if (bottle.config.isolation ?? .off).isOn, case .file(let url, let extra) = target,
           !url.standardizedFileURL.path.hasPrefix(bottle.directory.standardizedFileURL.path) {
            target = .file(try importIntoBottle(url), arguments: extra)
        }
        if (bottle.config.isolation ?? .off).isOn { await sealBottle() }

        var settings = resolvedSettings(for: target, overrides: overrides)
        let decision = decide(for: target, settings: settings)
        settings.backend = decision.backend
        // The user's own overrides still win over these.
        settings.dllOverrides = Graphics.overridesAvoidingD3DMetal(for: decision.backend, engine: engine)
            .merging(settings.dllOverrides ?? [:]) { _, user in user }

        // DLSS on MetalFX, only where the backend can take it.
        let dlss = DLSS.decide(requested: settings.dlss, backend: decision.backend, engine: engine)
        let dlssActive = dlss?.active == true
        settings.dlss = dlssActive ? true : nil
        // Toolkits imported before DLSS support lack nvngx.dll and the Unix
        // links; the Game Mode bundle holds a copy of that directory.
        if dlssActive, decision.backend == .d3dmetal, (try? GPTKImporter.installDLSS(in: engine)) == true,
           GameBundle.loader(for: engine) != nil {
            _ = try? await GameBundle.build(for: engine)
        }

        // Engines installed before the Game Mode bundle existed get it now.
        if GameBundle.loader(for: engine) == nil, engine.manifest.d3dmetalCapable {
            _ = try? await GameBundle.build(for: engine)
        }
        // Retina by default for ordinary programs (sharp text), but not for
        // games: they pick the panel's pixel size (3024x1964 on a 14" MacBook
        // Pro) for full screen, and Wine then opens a window twice the size of
        // the screen that takes the keyboard away (docs/SINOV.md, B28).
        let executables = executables(of: target)
        let drawsWith3D = Graphics.drawsWith3D(executables)
            || executables.contains { !Self.rendererModules(beside: $0).isEmpty }
        let isGame = drawsWith3D && !executables.contains(where: Self.isChromiumApp)
        await applyDisplayMode(retinaByDefault: !isGame)
        // D3DMetal writes NGX's registry value itself, and removes it again
        // when DLSS is off; DXMT does not, so it is written for every DXMT launch.
        if dlssActive, decision.backend == .dxmt { await applyNGXPath() }

        let runner = WineRunner.forBottle(bottle, engine: engine)
        var environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: settings)

        // Steam games are started directly rather than through `steam.exe
        // -applaunch`: a game started by Steam inherits the client's
        // environment and DLLs, so per-game settings would have no effect.
        // The game still needs the client running to sign in to Steam.
        var steamGame: (executable: URL, appID: Int)?
        if case .program(let program) = target, program.kind == .steam, let appID = program.steamAppID,
           let executable = Self.mainExecutable(ofSteamGameAt: URL(fileURLWithPath: program.location)) {
            try await ensureSteamClientRunning()
            steamGame = (executable, appID)
            environment["SteamAppId"] = String(appID)
            environment["SteamGameId"] = String(appID)
            environment["SteamOverlayGameId"] = String(appID)
        }

        // Epic and GOG games are started directly too, with what their store tool reports.
        var storeLaunch: StoreLaunch?
        if case .program(let program) = target, let storeID = program.storeID {
            switch program.kind {
            case .epic:
                storeLaunch = try await EpicStore().launch(storeID, engine: engine, bottle: bottle)
            case .gog:
                storeLaunch = GOGStore.launch(installedAt: URL(fileURLWithPath: program.location), id: storeID)
            case .executable, .steam:
                break
            }
        }

        // The DLLs in system32 serve every program in the bottle. While other
        // programs run (Steam, typically, which needs DXVK), they stay as they
        // are and this program gets its backend from its own folder instead:
        // Windows looks for DLLs next to the executable first.
        // Only folders inside the bottle: Ko'prik never writes DLLs next to a
        // program that lives elsewhere on the Mac (B23 in docs/SINOV.md).
        let bottleRoot = bottle.directory.standardizedFileURL.path
        let localDirectory = (steamGame?.executable.deletingLastPathComponent()
            ?? storeLaunch?.executable.deletingLastPathComponent()
            ?? executableDirectory(of: target))
            .flatMap { $0.standardizedFileURL.path.hasPrefix(bottleRoot) ? $0 : nil }
        if !BottleActivity.isRunning(bottle) {
            try Graphics.prepare(decision.backend, engine: engine, prefix: bottle.prefix, dlss: dlssActive)
            BottleActivity.setActiveBackend(decision.backend, of: bottle)
            if let localDirectory { try Graphics.clearLocal(in: localDirectory) }
        } else if let localDirectory {
            if BottleActivity.activeBackend(of: bottle) == decision.backend {
                try Graphics.clearLocal(in: localDirectory)
            } else {
                try Graphics.prepareLocal(decision.backend, engine: engine, directory: localDirectory, dlss: dlssActive)
            }
            // NGX finds its core library in system32 through the registry,
            // never beside the game; adding it there disturbs no one.
            if dlssActive { try Graphics.prepareDLSS(decision.backend, engine: engine, prefix: bottle.prefix) }
        } else if BottleActivity.activeBackend(of: bottle) != decision.backend {
            try Graphics.prepare(decision.backend, engine: engine, prefix: bottle.prefix, dlss: dlssActive)
            BottleActivity.setActiveBackend(decision.backend, of: bottle)
        } else if dlssActive {
            try Graphics.prepareDLSS(decision.backend, engine: engine, prefix: bottle.prefix)
        }

        let arguments: [String]
        var workingDirectory: URL?
        switch target {
        case .file(let url, let extra):
            arguments = WineRunner.startArguments(for: url, programArguments: Self.chromiumArguments(for: url, extra), wait: wait)
            workingDirectory = url.deletingLastPathComponent()
        case .command(let name, let extra):
            arguments = [name] + extra
            // Inside the bottle, so stopAll finds it among the bottle's processes
            // (it looks for leftovers by their working directory).
            workingDirectory = bottle.driveC
        case .program(let program):
            switch program.kind {
            case .executable:
                guard let url = program.executableURL(in: bottle) else {
                    throw KoprikError.invalidArgument("Cannot locate \(program.location) in the bottle.")
                }
                arguments = WineRunner.startArguments(for: url, programArguments: Self.chromiumArguments(for: url, program.arguments), wait: wait)
                workingDirectory = url.deletingLastPathComponent()
            case .epic, .gog:
                guard let storeLaunch else {
                    throw KoprikError.invalidArgument("Cannot find how to start \(program.name). Reinstall it from the store page.")
                }
                arguments = WineRunner.startArguments(for: storeLaunch.executable, programArguments: storeLaunch.arguments + program.arguments, wait: wait)
                workingDirectory = storeLaunch.workingDirectory
            case .steam:
                if let steamGame {
                    arguments = WineRunner.startArguments(for: steamGame.executable, programArguments: program.arguments, wait: wait)
                    workingDirectory = steamGame.executable.deletingLastPathComponent()
                } else {
                    // No obvious game executable: let Steam decide how to start it.
                    guard let steam = SteamLibrary.steamDirectory(in: bottle), let appID = program.steamAppID else {
                        throw KoprikError.invalidArgument("Steam is not installed in this bottle.")
                    }
                    arguments = [steamClientPath(steam), "-applaunch", String(appID)] + program.arguments
                    workingDirectory = steam
                }
            }
        }

        // DXVK 1.10.3 takes a frame cap only from a config file.
        if decision.backend == .dxvk, let rate = settings.maxFrameRate, rate > 0 {
            let file = bottle.directory.appending(path: "dxvk-\(rate).conf")
            if !FileManager.default.fileExists(atPath: file.path) {
                try? "dxgi.maxFrameRate = \(rate)\nd3d9.maxFrameRate = \(rate)\n".write(to: file, atomically: true, encoding: .utf8)
            }
            environment["DXVK_CONFIG_FILE"] = file.path
        }

        if isSteamClient(target) {
            // Steam's own interface is a Chromium view; async shader compilation keeps it responsive.
            environment["DXVK_ASYNC"] = environment["DXVK_ASYNC"] ?? "1"
            SteamLibrary.setGameOverlay(enabled: false, in: bottle)
        }

        let process = try runner.launch(
            arguments,
            environment: environment,
            workingDirectory: workingDirectory,
            logURL: bottle.newLogURL(label: target.label)
        )
        // Keeps the logs in bounds and Steam's window honest for as long as the bottle runs.
        BottleWatcher.ensureRunning(for: bottle)
        return Launch(process: process, graphics: decision, dlss: dlss, settings: settings, environment: environment, arguments: arguments)
    }

    /// Copies a file from the Mac into the bottle's Public Downloads folder
    /// (C:\\users\\Public\\Downloads\\Koprik) and returns the copy.
    ///
    /// Installers often need the files beside them (a repack's data archives,
    /// a game folder's DLLs), so when the file sits in a folder of its own the
    /// whole folder is copied. Not when that folder is a catch-all such as
    /// Downloads, Desktop or Documents: only the file then. On APFS the copy
    /// is a clone and takes no extra space.
    func importIntoBottle(_ url: URL) throws -> URL {
        let folder = bottle.driveC.appending(path: "users/Public/Downloads/Koprik", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manager = FileManager.default
        let parent = url.deletingLastPathComponent()
        if Self.isOwnFolder(parent) {
            let destination = folder.appending(path: parent.lastPathComponent, directoryHint: .isDirectory)
            let copied = destination.appending(path: url.lastPathComponent)
            if !manager.fileExists(atPath: copied.path) || !manager.contentsEqual(atPath: url.path, andPath: copied.path) {
                if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
                try manager.copyItem(at: parent, to: destination)
            }
            return copied
        }
        let destination = folder.appending(path: url.lastPathComponent)
        if manager.fileExists(atPath: destination.path) {
            if manager.contentsEqual(atPath: url.path, andPath: destination.path) { return destination }
            try manager.removeItem(at: destination)
        }
        try manager.copyItem(at: url, to: destination)
        return destination
    }

    /// Whether a folder belongs to one program rather than being a general
    /// place files collect in (home, Downloads, Desktop, Documents, a volume root).
    static func isOwnFolder(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = folder.standardizedFileURL.path
        let home = home.standardizedFileURL.path
        let general = [home, "/", "/Volumes", "/Applications", "/tmp", "/private/tmp"]
            + ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures", "Public"].map { home + "/" + $0 }
        if general.contains(path) { return false }
        // A mounted volume's root (an installer disc image) is the program's own folder.
        let components = folder.standardizedFileURL.pathComponents
        if components.count == 3, components[1] == "Volumes" { return true }
        return components.count > 2
    }

    /// Removes the drive letters and folder links that point out of an
    /// isolated bottle, once. The sandbox already blocks them; this keeps
    /// Windows programs from even seeing the Mac's disk.
    private func sealBottle() async {
        let marker = bottle.directory.appending(path: ".sealed")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        do {
            try BottleTools(bottle: bottle, engine: engine).restrictFileAccess()
            FileManager.default.createFile(atPath: marker.path, contents: nil)
        } catch {
            // The sandbox still protects the Mac if this fails.
        }
    }

    /// Writes the bottle's full-screen mode into Wine's Mac driver settings,
    /// once per change. The driver reads it when each program starts.
    private func applyDisplayMode(retinaByDefault: Bool) async {
        let capture = bottle.config.exclusiveFullscreen ?? true
        let retina = bottle.config.highResolution ?? retinaByDefault
        let wanted = "capture=\(capture ? "Y" : "N");retina=\(retina ? "Y" : "N")"
        let marker = bottle.directory.appending(path: ".display-mode")
        if (try? String(contentsOf: marker, encoding: .utf8)) == wanted { return }
        // One `reg import` instead of a `reg add` per value, each of which was
        // a Wine process of its own: five took 1.9 s with the bottle running
        // and 3.3 s without, the import 0.4 s and 1.9 s. It changes whenever
        // a bottle switches between a game and an ordinary program (Steam).
        let file = bottle.driveC.appending(path: "windows/temp/koprik-display-mode.reg")
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.displayModeRegistry(capture: capture, retina: retina).write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Self.baseSettings(engine: engine, bottle: bottle))
        let status = try? await WineRunner.forBottle(bottle, engine: engine).run(
            ["reg", "import", #"C:\windows\temp\koprik-display-mode.reg"#],
            environment: environment,
            logURL: bottle.newLogURL(label: "display-mode")
        )
        if status == 0 { try? wanted.write(to: marker, atomically: true, encoding: .utf8) }
    }

    /// The display mode as a file for `reg import`, in the plain-text
    /// REGEDIT4 format (version 5 files are UTF-16 on Windows).
    static func displayModeRegistry(capture: Bool, retina: Bool) -> String {
        [
            "REGEDIT4",
            "",
            #"[HKEY_CURRENT_USER\Software\Wine\Mac Driver]"#,
            #""CaptureDisplaysForFullscreen"="\#(capture ? "Y" : "N")""#,
            // Retina: Wine draws at the panel's pixel resolution, and Windows
            // scales its interface to 200% (192 DPI) so it keeps its size.
            #""RetinaMode"="\#(retina ? "Y" : "N")""#,
            "",
            #"[HKEY_CURRENT_USER\Control Panel\Desktop]"#,
            #""LogPixels"=dword:\#(retina ? "000000c0" : "00000060")"#,
            #""FontSmoothing"="2""#,
            #""FontSmoothingType"=dword:00000002"#,
            "",
        ].joined(separator: "\r\n")
    }

    /// Tells NVIDIA's NGX loader that its core library is in system32, where
    /// `Graphics.prepareDLSS` puts it. Without the value a game finds no NGX
    /// and hides its DLSS option. Not remembered between launches: a
    /// D3DMetal run without DLSS in the same bottle deletes the value.
    private func applyNGXPath() async {
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Self.baseSettings(engine: engine, bottle: bottle))
        _ = try? await WineRunner.forBottle(bottle, engine: engine)
            .run(DLSS.registryCommand, environment: environment, logURL: bottle.newLogURL(label: "dlss"))
    }

    /// Starts the Windows Steam client in the background if it is not running,
    /// and waits until it can serve games.
    public func ensureSteamClientRunning(timeout: Duration = .seconds(60)) async throws {
        guard let steam = SteamLibrary.steamDirectory(in: bottle) else {
            throw KoprikError.invalidArgument("Steam is not installed in this bottle.")
        }
        // Steam in another bottle does not count (B45).
        if await BottleActivity.isProcessRunning(named: "steam.exe", in: bottle) {
            BottleWatcher.ensureRunning(for: bottle)
            return
        }

        // A webhelper left over from a crashed client blocks a new one (see B2
        // in docs/SINOV.md), and so can programs a dead server left behind (B9).
        if await BottleActivity.isProcessRunning(named: "steamwebhelper.exe", in: bottle) {
            await stopAll()
        } else if !BottleActivity.isRunning(bottle) {
            await BottleActivity.killOrphans(of: bottle)
        }

        SteamLibrary.setGameOverlay(enabled: false, in: bottle)
        if !BottleActivity.isRunning(bottle) {
            try Graphics.prepare(.dxvk, engine: engine, prefix: bottle.prefix)
            BottleActivity.setActiveBackend(.dxvk, of: bottle)
        }
        _ = try WineRunner.forBottle(bottle, engine: engine).launch(
            [steamClientPath(steam), "-silent"],
            environment: WineEnvironment.build(
                engine: engine, prefix: bottle.prefix,
                settings: LaunchSettings.resolve([engine.defaultSettings, bottle.config.settings, LaunchSettings(backend: .dxvk)])
            ),
            workingDirectory: steam,
            logURL: bottle.newLogURL(label: "Steam")
        )
        BottleWatcher.ensureRunning(for: bottle)
        // A game whose client is not signed in yet fails SteamAPI_Init and
        // aborts (c0000409), so wait for Steam's own "Logged On" line.
        let connectionLog = steam.appending(path: "logs/connection_log.txt")
        let alreadyLogged = (try? FileManager.default.attributesOfItem(atPath: connectionLog.path)[.size] as? NSNumber)?.intValue ?? 0
        let deadline = ContinuousClock.now + timeout
        var helperSeen: ContinuousClock.Instant?
        while ContinuousClock.now < deadline {
            if let handle = try? FileHandle(forReadingFrom: connectionLog) {
                try? handle.seek(toOffset: UInt64(alreadyLogged))
                let fresh = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
                try? handle.close()
                if fresh.contains("[Logged On") {
                    try? await Task.sleep(for: .seconds(2))
                    return
                }
            }
            // Offline, or signed out: once the interface is up there is nothing more to wait for.
            if helperSeen == nil, await BottleActivity.isProcessRunning(named: "steamwebhelper.exe", in: bottle) {
                helperSeen = .now
            }
            if let helperSeen, ContinuousClock.now - helperSeen > .seconds(20) { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The Steam client as a Windows path. Started by a Unix path, Wine shows
    /// the process under that path in `ps`, where it is not recognised as a
    /// Windows program (and Steam was started six times over before this).
    private func steamClientPath(_ steam: URL) -> String {
        let client = steam.appending(path: "steam.exe")
        return WindowsPath.windowsPath(for: client, prefix: bottle.prefix) ?? client.path
    }

    /// Steam's own programs and Wine's background processes: a bottle running
    /// only these has nothing of the user's open apart from Steam.
    static let steamSessionNames: Set<String> = [
        "steam.exe", "steamwebhelper.exe", "steamservice.exe", "steamerrorreporter.exe", "steamerrorreporter64.exe",
        "gameoverlayui.exe", "gameoverlayui64.exe",
        "services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe", "explorer.exe", "rpcss.exe", "lsass.exe",
        "start.exe", "conhost.exe", "tasklist.exe", "winemenubuilder.exe", "wineboot.exe",
    ]

    /// Whether Steam may be quit: it is running and nothing else is, so no game loses its client.
    static func canQuitSteam(running names: Set<String>) -> Bool {
        names.contains("steam.exe") && names.isSubset(of: steamSessionNames)
    }

    /// Quits the Steam client the way its own Exit command does and ends the
    /// bottle with it. Used when the user closed Steam's window from macOS
    /// (`SteamWindowWatch`), which otherwise comes straight back (B37 in
    /// docs/SINOV.md). Does nothing while a game or any other program runs in
    /// the bottle. Returns whether Steam was quit.
    @discardableResult
    public func quitSteamClient() async -> Bool {
        guard let steam = SteamLibrary.steamDirectory(in: bottle),
              let running = await windowsProgramNames(), Self.canQuitSteam(running: running)
        else { return false }
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Self.baseSettings(engine: engine, bottle: bottle))
        _ = try? WineRunner.forBottle(bottle, engine: engine).launch(
            [steamClientPath(steam), "-shutdown"],
            environment: environment,
            workingDirectory: steam,
            logURL: bottle.newLogURL(label: "steam-quit")
        )
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(1))
            if let names = await windowsProgramNames(), !names.contains("steam.exe") { break }
        }
        // A webhelper can hang after -shutdown (B2) and Steam's service stays
        // behind; unless the user started something meanwhile, end the bottle.
        if let names = await windowsProgramNames(), names.isSubset(of: Self.steamSessionNames) {
            await stopAll()
        }
        return true
    }

    /// Lowercased names of the Windows programs running in this bottle, as
    /// Wine's `tasklist` reports them. Empty when the bottle is not running
    /// (asking then would start it), nil when `tasklist` gave no answer.
    func windowsProgramNames() async -> Set<String>? {
        guard BottleActivity.isRunning(bottle) else { return [] }
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Self.baseSettings(engine: engine, bottle: bottle))
        let log = bottle.newLogURL(label: "tasklist")
        defer { try? FileManager.default.removeItem(at: log) }
        _ = try? await WineRunner.forBottle(bottle, engine: engine)
            .run(["tasklist", "/fo", "csv", "/nh"], environment: environment, logURL: log)
        let names = Self.programNames(inTasklistCSV: (try? String(contentsOf: log, encoding: .utf8)) ?? "")
        return names.isEmpty ? nil : names
    }

    /// Program names from `tasklist /fo csv /nh` output, whose lines start
    /// with the quoted image name. Wine's own messages in the same log are skipped.
    static func programNames(inTasklistCSV output: String) -> Set<String> {
        Set(output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            guard line.hasPrefix("\"") else { return nil }
            let name = line.dropFirst().prefix { $0 != "\"" }
            return name.isEmpty ? nil : name.lowercased()
        })
    }

    /// Closes one program the way Windows would (a close request first, then
    /// termination), leaving the rest of the bottle running.
    public func stop(programNamed executableName: String) async {
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Launcher.baseSettings(engine: engine, bottle: bottle))
        let runner = WineRunner.forBottle(bottle, engine: engine)
        let log = bottle.newLogURL(label: "stop")
        _ = try? await runner.run(["taskkill", "/IM", executableName], environment: environment, logURL: log)
        await BottleActivity.waitForProcess(named: executableName, in: bottle, toExitWithin: .seconds(10))
        if await BottleActivity.isProcessRunning(named: executableName, in: bottle) {
            _ = try? await runner.run(["taskkill", "/F", "/IM", executableName], environment: environment, logURL: log)
        }
    }

    /// The Windows program that does it, built from scripts/fullscreen-helper.
    static var fullScreenHelper: URL? {
        Bundle.module.url(forResource: "koprik-fullscreen", withExtension: "exe")
    }

    /// Puts a running program's window back into full screen: no frame,
    /// covering its display, as games start. Wine shows only resizable
    /// windows with a working green button, so a game that dropped to a
    /// framed window after losing focus had no way back (B39 in docs/SINOV.md).
    /// Returns whether a window of the program was found.
    @discardableResult
    public func makeFullScreen(programNamed executableName: String) async -> Bool {
        guard let helper = Self.fullScreenHelper else { return false }
        // Copied into the bottle: an isolated bottle cannot read the app or the CLI's folder.
        let placed = bottle.driveC.appending(path: "windows/koprik-fullscreen.exe")
        let manager = FileManager.default
        if !manager.contentsEqual(atPath: helper.path, andPath: placed.path) {
            try? manager.removeItem(at: placed)
            guard (try? manager.copyItem(at: helper, to: placed)) != nil else { return false }
        }
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Self.baseSettings(engine: engine, bottle: bottle))
        let status = try? await WineRunner.forBottle(bottle, engine: engine).run(
            [#"C:\windows\koprik-fullscreen.exe"#, executableName],
            environment: environment,
            workingDirectory: bottle.driveC,
            logURL: bottle.newLogURL(label: "fullscreen")
        )
        return status == 0
    }

    /// The executable a Steam game is most likely started with.
    ///
    /// In order: an executable named like the game's folder (Brawlhalla's is
    /// a 185 KB stub, so size alone misleads), then the largest one near the
    /// top of the folder, then the largest anywhere.
    public static func mainExecutable(ofSteamGameAt folder: URL) -> URL? {
        let candidates = gameExecutables(in: folder, limit: 16, minimumSize: 64 * 1024)
        let folderName = normalized(folder.lastPathComponent)
        if let named = candidates.first(where: {
            let name = normalized($0.deletingPathExtension().lastPathComponent)
            return name == folderName || (name.count > 3 && folderName.hasPrefix(name)) || (folderName.count > 3 && name.hasPrefix(folderName))
        }) {
            return named
        }
        let depth = folder.standardizedFileURL.pathComponents.count
        let shallow = candidates.filter { $0.deletingLastPathComponent().standardizedFileURL.pathComponents.count <= depth + 2 }
        return shallow.first ?? candidates.first
    }

    private static func normalized(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The folder of the executable the target runs, where DLLs placed next to it take effect.
    private func executableDirectory(of target: LaunchTarget) -> URL? {
        switch target {
        case .file(let url, _):
            url.pathExtension.lowercased() == "exe" ? url.deletingLastPathComponent() : nil
        case .program(let program) where program.kind == .executable:
            program.executableURL(in: bottle).map { $0.deletingLastPathComponent() }
        case .program, .command:
            nil
        }
    }

    /// Stops everything running in the bottle.
    public func stopAll() async {
        let environment = WineEnvironment.build(engine: engine, prefix: bottle.prefix, settings: Launcher.baseSettings(engine: engine, bottle: bottle))
        // `wineserver -k` exits non-zero when nothing was running, which is fine here.
        _ = try? await WineRunner.forBottle(bottle, engine: engine)
            .wineserver(["-k"], environment: environment, logURL: bottle.newLogURL(label: "kill"))
        await BottleActivity.killOrphans(of: bottle)
    }

    // MARK: Helpers

    /// Whether an executable is a Chromium or Electron app (Notion, Discord,
    /// Slack, Spotify, Teams, VS Code ...). They ship Chromium's resource
    /// packs and ANGLE beside the executable.
    static func isChromiumApp(_ executable: URL) -> Bool {
        let folder = executable.deletingLastPathComponent()
        let manager = FileManager.default
        let markers = ["chrome_100_percent.pak", "resources.pak", "libEGL.dll", "resources/app.asar", "snapshot_blob.bin"]
        return markers.filter { manager.fileExists(atPath: folder.appending(path: $0).path) }.count >= 2
    }

    /// Arguments for a Chromium or Electron app, with its GPU work moved into
    /// the browser process. Chromium normally talks to a separate GPU process
    /// through pipes, and under Wine every message goes through wineserver;
    /// measured on Notion, a third of mouse hovers then took over a second to
    /// show, and with `--in-process-gpu` all of them showed in 20-60 ms
    /// (docs/SINOV.md, B24). Other executables get their arguments unchanged.
    static func chromiumArguments(for executable: URL, _ arguments: [String]) -> [String] {
        guard isChromiumApp(executable), !arguments.contains("--in-process-gpu") else { return arguments }
        return ["--in-process-gpu"] + arguments
    }

    /// Executables of launchers whose interface is a Chromium view.
    private static let storeLauncherNames: Set<String> = [
        "steam.exe", "steamwebhelper.exe", "epicgameslauncher.exe", "galaxyclient.exe", "battle.net.exe",
        "battle.net launcher.exe", "eadesktop.exe", "ealauncher.exe", "ubisoftconnect.exe", "upc.exe",
    ]

    private func isStoreLauncher(_ target: LaunchTarget) -> Bool {
        let path: String
        switch target {
        case .program(let program):
            // Games from Steam are not launchers: they are started directly
            // and pick their backend like any other program.
            if program.kind == .steam { return false }
            path = program.location
        case .file(let url, _):
            path = url.path
        case .command(let name, _):
            path = name
        }
        let lowered = path.lowercased().replacingOccurrences(of: "\\", with: "/")
        let name = lowered.split(separator: "/").last.map(String.init) ?? lowered
        return Self.storeLauncherNames.contains(name) || lowered.contains("rockstar games/launcher")
    }

    private func isSteamClient(_ target: LaunchTarget) -> Bool {
        switch target {
        case .program(let program):
            program.kind == .steam || program.location.lowercased().hasSuffix("steam.exe")
        case .file(let url, _):
            url.lastPathComponent.lowercased() == "steam.exe"
        case .command(let name, _):
            name.lowercased().hasSuffix("steam.exe")
        }
    }

    /// Files whose import tables tell which Direct3D version the target uses.
    /// Engines that load their renderer at run time: the executable imports
    /// no Direct3D, a DLL beside it draws (CryEngine's `CryRenderD3D11.dll`,
    /// Unity's `UnityPlayer.dll`). Only their names count: CryEngine's
    /// Direct3D renderer itself loads d3d11 at run time, while its spare
    /// OpenGL renderer imports opengl32, so their import tables would point
    /// the backend choice at wined3d (docs/SINOV.md, B41).
    static func rendererModules(beside executable: URL) -> [URL] {
        let folder = executable.deletingLastPathComponent()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.filter { name in
            let lowered = name.lowercased()
            return lowered.hasSuffix(".dll") && (lowered.contains("render") || lowered == "unityplayer.dll")
        }.sorted().map { folder.appending(path: $0) }
    }

    private func executables(of target: LaunchTarget) -> [URL] {
        switch target {
        case .file(let url, _):
            return url.pathExtension.lowercased() == "exe" ? [url] : []
        case .command(let name, _):
            return WindowsPath.hostURL(for: name, prefix: bottle.prefix).map { [$0] } ?? []
        case .program(let program):
            switch program.kind {
            case .executable:
                return program.executableURL(in: bottle).map { [$0] } ?? []
            case .steam, .epic:
                return Self.gameExecutables(in: URL(fileURLWithPath: program.location))
            case .gog:
                let folder = URL(fileURLWithPath: program.location)
                if let storeID = program.storeID, let launch = GOGStore.launch(installedAt: folder, id: storeID) {
                    return [launch.executable]
                }
                return Self.gameExecutables(in: folder)
            }
        }
    }

    /// The larger executables in a game folder, a few levels deep. Small files
    /// are skipped: they are crash reporters, redistributable installers and
    /// the like, and would only blur the picture.
    public static func gameExecutables(in folder: URL, limit: Int = 12, minimumSize: Int = 512 * 1024) -> [URL] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { return [] }
        var found: [(url: URL, size: Int)] = []
        for case let url as URL in enumerator {
            if enumerator.level > 4 { enumerator.skipDescendants(); continue }
            guard url.pathExtension.lowercased() == "exe",
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, let size = values.fileSize, size > minimumSize else { continue }
            let lowered = url.lastPathComponent.lowercased()
            if ["redist", "setup", "install", "crash", "unins", "vc_", "dxsetup", "dotnet"].contains(where: lowered.contains) { continue }
            found.append((url, size))
        }
        return found.sorted { $0.size > $1.size }.prefix(limit).map(\.url)
    }
}

/// What is going on inside a bottle right now, read from the outside.
public enum BottleActivity {
    /// Whether a `wineserver` is serving the bottle.
    ///
    /// Wine keeps a socket for each prefix under `/tmp/.wine-<uid>/`, in a
    /// folder named after the prefix directory's device and inode numbers.
    public static func isRunning(_ bottle: Bottle) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: bottle.prefix.path),
              let device = (attributes[.systemNumber] as? NSNumber)?.uint64Value,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        else { return false }
        let socket = "/tmp/.wine-\(getuid())/server-\(String(device, radix: 16))-\(String(inode, radix: 16))/socket"
        // The socket file outlives a killed server, so existence proves
        // nothing (B10 in docs/SINOV.md): only a server that accepts counts.
        return canConnect(toUnixSocket: socket)
    }

    static func canConnect(toUnixSocket path: String) -> Bool {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, length) }
        }
        return result == 0
    }

    private static func backendFile(of bottle: Bottle) -> URL {
        bottle.directory.appending(path: ".active-backend")
    }

    /// The backend whose DLLs were last placed in the bottle.
    public static func activeBackend(of bottle: Bottle) -> GraphicsBackend? {
        (try? String(contentsOf: backendFile(of: bottle), encoding: .utf8))
            .flatMap { GraphicsBackend(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static func setActiveBackend(_ backend: GraphicsBackend, of bottle: Bottle) {
        try? backend.rawValue.write(to: backendFile(of: bottle), atomically: true, encoding: .utf8)
    }

    /// Windows processes running on this Mac: Wine writes their Windows
    /// command line, such as `C:\...`, where `ps` shows a process's command.
    public static func windowsProcesses() async -> [WindowsProcess] {
        let now = Date.now.timeIntervalSince1970
        let entries = ProcessTable.entries().sorted { $0.pid < $1.pid }
        ProcessTable.keepSamples(for: Set(entries.map(\.pid)))
        return entries.compactMap { entry in
            guard let path = windowsExecutable(inCommand: entry.command) else { return nil }
            let usage = ProcessTable.usage(of: entry.pid)
            return WindowsProcess(
                pid: entry.pid,
                name: path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path,
                path: path,
                residentBytes: usage?.residentBytes ?? 0,
                memoryBytes: usage?.footprintBytes ?? 0,
                cpuPercent: usage.map {
                    ProcessTable.cpuPercent(pid: entry.pid, started: entry.started, cpuNanoseconds: $0.cpuNanoseconds, now: now)
                } ?? 0,
                elapsed: ProcessTable.elapsedText(now - entry.started),
                workingDirectory: ProcessTable.workingDirectory(of: entry.pid)
            )
        }
    }

    /// The executable a Windows process runs, from its command line, or nil
    /// for any other process.
    static func windowsExecutable(inCommand command: String) -> String? {
        let isWindowsPath = command.count > 3 && command.dropFirst().hasPrefix(":\\") && command.first?.isLetter == true
        // Programs Wine was given a Unix path for keep it in their command line.
        let isUnixPathInAPrefix = command.hasPrefix("/") && command.contains("/drive_c/")
            && command.range(of: ".exe", options: .caseInsensitive) != nil
        guard isWindowsPath || isUnixPathInAPrefix else { return nil }
        return command.range(of: ".exe", options: .caseInsensitive).map { String(command[..<$0.upperBound]) } ?? command
    }

    /// The Windows processes that may belong to the bottle. Wine gives a
    /// program the working folder it was started in and its own services
    /// one in system32, so a process working inside another bottle is
    /// another bottle's; one working outside every bottle (a program opened
    /// from a Mac folder) cannot be told apart and counts for each. Steam
    /// running in one bottle was taken to be running in all of them, and a
    /// Steam game in another bottle then started without its client (B45).
    public static func windowsProcesses(in bottle: Bottle) async -> [WindowsProcess] {
        guard isRunning(bottle) else { return [] }
        return filter(await windowsProcesses(), to: bottle)
    }

    /// Of a process list already taken, the processes that may belong to the bottle.
    public static func filter(_ processes: [WindowsProcess], to bottle: Bottle) -> [WindowsProcess] {
        let own = Sandbox.realPath(bottle.directory.path) + "/"
        let bottles = Sandbox.realPath(bottle.directory.deletingLastPathComponent().path) + "/"
        return processes.filter { belongs($0, toBottleAt: own, among: bottles) }
    }

    static func belongs(_ process: WindowsProcess, toBottleAt own: String, among bottles: String) -> Bool {
        let places = [process.workingDirectory, process.path.hasPrefix("/") ? process.path : nil].compactMap { $0 }
        if places.contains(where: { ($0 + "/").hasPrefix(own) }) { return true }
        return !places.contains { $0.hasPrefix(bottles) }
    }

    /// Kills Windows processes of this bottle that no wineserver looks after.
    ///
    /// When a wineserver dies abnormally its clients can linger, some of them
    /// spinning a CPU core (B9 in docs/SINOV.md), and `wineserver -k` from a
    /// new server cannot see them. They are recognised by a working directory
    /// inside the bottle's prefix.
    public static func killOrphans(of bottle: Bottle) async {
        let prefix = Sandbox.realPath(bottle.prefix.path) + "/"
        for process in await windowsProcesses() {
            if let directory = process.workingDirectory, (directory + "/").hasPrefix(prefix) {
                kill(process.pid, SIGKILL)
            }
        }
    }

    public static func isProcessRunning(named name: String, in bottle: Bottle) async -> Bool {
        await windowsProcesses(in: bottle).contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public static func waitForProcess(named name: String, in bottle: Bottle, toExitWithin timeout: Duration) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await !isProcessRunning(named: name, in: bottle) { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

public struct WindowsProcess: Sendable, Equatable, Identifiable {
    public var pid: Int32
    public var name: String
    public var path: String
    public var residentBytes: Int64
    /// Memory as Activity Monitor counts it, Metal's allocations included.
    public var memoryBytes: Int64
    public var cpuPercent: Double
    public var elapsed: String
    /// Where the process works: inside its bottle for Wine's services and
    /// programs installed there.
    public var workingDirectory: String?

    public var id: Int32 { pid }
}

extension Program {
    /// The executable that runs when this program plays, whatever its kind.
    public func mainExecutable(in bottle: Bottle) -> URL? {
        switch kind {
        case .executable:
            executableURL(in: bottle)
        case .steam, .epic:
            Launcher.mainExecutable(ofSteamGameAt: URL(fileURLWithPath: location))
        case .gog:
            storeID.flatMap { GOGStore.launch(installedAt: URL(fileURLWithPath: location), id: $0)?.executable }
                ?? Launcher.mainExecutable(ofSteamGameAt: URL(fileURLWithPath: location))
        }
    }
}

import Foundation

/// Which Direct3D translation layers an engine can offer.
public struct GraphicsCapabilities: Sendable, Equatable {
    public var dxmt: Bool
    public var dxvk: Bool
    public var d3dmetal: Bool
    /// D3DMetal can take DLSS: the toolkit brought Apple's `nvngx-on-metalfx.dll`.
    public var d3dmetalDLSS: Bool = false
    /// DXMT can take DLSS: it ships `nvngx.dll` and `nvapi64.dll`.
    public var dxmtDLSS: Bool = false

    public func supports(_ backend: GraphicsBackend) -> Bool {
        switch backend {
        case .auto, .wined3d: true
        case .dxmt: dxmt
        case .dxvk: dxvk
        case .d3dmetal: d3dmetal
        }
    }
}

/// A backend choice together with the reason for it, so the interface can
/// explain what "Auto" did.
public struct GraphicsDecision: Sendable, Equatable {
    public var backend: GraphicsBackend
    public var reason: String
}

/// Selects a Direct3D backend and makes a bottle ready for it.
///
/// How switching works on a winecx-gptk engine (confirmed against the engine
/// and against Whisky's source):
/// - DXMT and DXVK are ordinary Windows DLLs. They are copied into the
///   bottle's `system32`/`syswow64` and chosen with `WINEDLLOVERRIDES`.
/// - D3DMetal lives in the engine itself, once Apple's Game Porting Toolkit
///   has been imported: its DLLs replace Wine's builtin Direct3D DLLs.
/// - wined3d is Wine's own implementation, reached by leaving the builtin
///   DLLs in place and setting `WINED3DMETAL=0`.
///
/// Both DXMT and DXVK use the file names `d3d11.dll` and `d3d10core.dll`, so
/// a bottle holds one of them at a time; `prepare` swaps them before a launch.
public enum Graphics {
    /// Every file name a backend may place in the bottle. NGX's core library
    /// (`DLSS.coreNames`) is placed separately, and only when DLSS is on.
    static let managedNames = ["d3d9.dll", "d3d10core.dll", "d3d11.dll", "dxgi.dll", "d3d10.dll", "winemetal.dll", "nvapi64.dll"]

    /// DXMT's NVIDIA libraries carry Wine's builtin marker, so Wine would
    /// load whatever `nvapi64.dll` the engine has instead of the copy in
    /// system32: on an engine with the Game Porting Toolkit that is Apple's,
    /// which does not work with DXMT. Placed without the marker they load as
    /// the ordinary Windows DLLs they are. (winemetal keeps its marker on
    /// purpose: the engine's own copy is the one that matches its Unix half.)
    static let unmarkedFromDXMT: Set<String> = ["nvapi64.dll", "nvngx.dll", "_nvngx.dll"]

    private static func componentDirectory(_ name: String, in engine: Engine) -> URL {
        engine.wineRoot.deletingLastPathComponent().appending(path: name, directoryHint: .isDirectory)
    }

    /// Whether a program draws with Direct3D or OpenGL, which is what games do.
    public static func drawsWith3D(_ executables: [URL]) -> Bool {
        let libraries: Set<String> = ["d3d8.dll", "d3d9.dll", "d3d10.dll", "d3d10_1.dll", "d3d11.dll", "d3d12.dll", "dxgi.dll", "ddraw.dll", "opengl32.dll", "vulkan-1.dll"]
        return executables.contains { !libraries.isDisjoint(with: PEFile(url: $0)?.importedLibraries ?? []) }
    }

    public static func capabilities(of engine: Engine) -> GraphicsCapabilities {
        let manager = FileManager.default
        func has(_ component: String) -> Bool {
            manager.fileExists(atPath: componentDirectory(component, in: engine).appending(path: "x64/d3d11.dll").path)
        }
        let external = engine.wineRoot.appending(path: "lib/external", directoryHint: .isDirectory)
        let d3dmetal = manager.fileExists(atPath: external.appending(path: "libd3dshared.dylib").path)
            && manager.fileExists(atPath: external.appending(path: "D3DMetal.framework").path)
        let dxmtPayload = componentDirectory("DXMT", in: engine).appending(path: "x64", directoryHint: .isDirectory)
        return GraphicsCapabilities(
            dxmt: has("DXMT"),
            dxvk: has("DXVK"),
            d3dmetal: d3dmetal,
            d3dmetalDLSS: d3dmetal && manager.fileExists(atPath: GPTKImporter.windowsDirectory(of: engine).appending(path: DLSS.appleCoreName).path),
            dxmtDLSS: has("DXMT")
                && manager.fileExists(atPath: dxmtPayload.appending(path: "nvngx.dll").path)
                && manager.fileExists(atPath: dxmtPayload.appending(path: "nvapi64.dll").path)
        )
    }

    /// Turns the user's choice into a concrete backend.
    ///
    /// For `auto` the decision follows the Direct3D version the program
    /// imports. `executables` may list several files (a game folder often has
    /// a small launcher beside the real binary); the newest API found wins.
    public static func decide(
        requested: GraphicsBackend?,
        engine: Engine,
        executables: [URL]
    ) -> GraphicsDecision {
        let capabilities = capabilities(of: engine)
        let files = executables.compactMap { PEFile(url: $0) }
        // D3DMetal runs 64-bit programs only; a 32-bit game on it stops with
        // "A DirectX 10 or better graphics card is required" (docs/SINOV.md, B27).
        let only32Bit = !files.isEmpty && files.allSatisfy { !$0.is64Bit }
        if let requested, requested != .auto {
            if requested == .d3dmetal, only32Bit {
                let fallback = decide(requested: .auto, engine: engine, executables: executables)
                return GraphicsDecision(backend: fallback.backend, reason: "D3DMetal runs 64-bit programs only and this one is 32-bit. \(fallback.reason)")
            }
            if capabilities.supports(requested) {
                return GraphicsDecision(backend: requested, reason: "Chosen in settings.")
            }
            let fallback = decide(requested: .auto, engine: engine, executables: executables)
            return GraphicsDecision(
                backend: fallback.backend,
                reason: "\(requested.displayName) is not available in this engine. \(fallback.reason)"
            )
        }

        var imports: Set<String> = []
        for file in files { imports.formUnion(file.importedLibraries) }
        let usesD3D12 = imports.contains("d3d12.dll")
        let usesD3D11 = !imports.isDisjoint(with: ["d3d11.dll", "d3d10.dll", "d3d10_1.dll", "dxgi.dll"])
        let usesOld = !imports.isDisjoint(with: ["d3d9.dll", "d3d8.dll", "ddraw.dll", "opengl32.dll"])

        if usesD3D12 {
            if capabilities.d3dmetal, !only32Bit {
                return GraphicsDecision(backend: .d3dmetal, reason: "The program uses Direct3D 12, which D3DMetal handles.")
            }
            if capabilities.dxmt, usesD3D11 {
                return GraphicsDecision(backend: .dxmt, reason: "The program can use Direct3D 11. Direct3D 12 needs the Game Porting Toolkit, which is not imported.")
            }
            return GraphicsDecision(backend: .wined3d, reason: "The program uses Direct3D 12. Import the Game Porting Toolkit for it to run well.")
        }
        if usesD3D11, !usesOld || imports.contains("d3d11.dll") {
            if capabilities.dxmt {
                return GraphicsDecision(backend: .dxmt, reason: "The program uses Direct3D 10/11, which DXMT translates to Metal.")
            }
            if capabilities.d3dmetal, !only32Bit {
                return GraphicsDecision(backend: .d3dmetal, reason: "The program uses Direct3D 10/11.")
            }
            if capabilities.dxvk {
                return GraphicsDecision(backend: .dxvk, reason: "The program uses Direct3D 10/11.")
            }
        }
        if usesOld {
            return GraphicsDecision(backend: .wined3d, reason: "The program uses Direct3D 9 or older, or OpenGL, which Wine handles itself.")
        }
        // Nothing recognisable in the import table: launchers, .NET programs and
        // engines that load Direct3D at run time. DXMT covers the common case.
        if capabilities.dxmt {
            return GraphicsDecision(backend: .dxmt, reason: "No Direct3D version found in the program file, so the most widely compatible backend is used.")
        }
        return GraphicsDecision(backend: .wined3d, reason: "No other backend is available in this engine.")
    }

    /// Puts the backend's DLLs into the bottle and restores Wine's own copies
    /// of every managed file the backend does not provide.
    ///
    /// Files are only rewritten when their content differs, so repeated
    /// launches cost a few stat calls. With `dlss` the backend's NGX library
    /// goes into system32 as well (`prepareDLSS`); without it any copy there
    /// is removed.
    public static func prepare(_ backend: GraphicsBackend, engine: Engine, prefix: URL, dlss: Bool = false) throws {
        try prepareDirect3D(backend, engine: engine, prefix: prefix)
        try prepareDLSS(dlss ? backend : nil, engine: engine, prefix: prefix)
    }

    private static func prepareDirect3D(_ backend: GraphicsBackend, engine: Engine, prefix: URL) throws {
        let component: URL? = switch backend {
        case .dxmt: componentDirectory("DXMT", in: engine)
        case .dxvk: componentDirectory("DXVK", in: engine)
        case .auto, .d3dmetal, .wined3d: nil
        }
        let windows = prefix.appending(path: "drive_c/windows", directoryHint: .isDirectory)
        let targets: [(payload: String, builtin: String, destination: URL)] = [
            ("x64", "x86_64-windows", windows.appending(path: "system32", directoryHint: .isDirectory)),
            ("x32", "i386-windows", windows.appending(path: "syswow64", directoryHint: .isDirectory)),
        ]
        let manager = FileManager.default
        for target in targets where manager.fileExists(atPath: target.destination.path) {
            for name in managedNames {
                let destination = target.destination.appending(path: name)
                let fromBackend = component?.appending(path: "\(target.payload)/\(name)")
                let fromEngine = builtinDLL(name, architecture: target.builtin, engine: engine, backend: backend)

                if let fromBackend, manager.fileExists(atPath: fromBackend.path) {
                    try install(fromBackend, at: destination, removingBuiltinMarker: backend == .dxmt && unmarkedFromDXMT.contains(name))
                } else if manager.fileExists(atPath: fromEngine.path) {
                    try install(fromEngine, at: destination)
                } else if manager.fileExists(atPath: destination.path) {
                    // A leftover from another backend with no builtin counterpart.
                    try manager.removeItem(at: destination)
                }
            }
        }
    }

    /// Puts NGX's core library for `backend` into system32 under both names
    /// NGX loads it by, or removes them when `backend` is `nil` (DLSS off) or
    /// has none. DLSS is 64-bit only, so syswow64 never keeps a copy.
    ///
    /// - D3DMetal: the engine's builtin `nvngx.dll`, which
    ///   `GPTKImporter.installDLSS` made from Apple's `nvngx-on-metalfx.dll`.
    ///   It keeps the builtin marker, so Wine loads it from the engine
    ///   together with its Unix half.
    /// - DXMT: its own `nvngx.dll`, without the marker.
    ///
    /// Adding these files never disturbs other programs of a running bottle,
    /// so the launcher calls this even when the rest of system32 must stay.
    public static func prepareDLSS(_ backend: GraphicsBackend?, engine: Engine, prefix: URL) throws {
        let manager = FileManager.default
        let windows = prefix.appending(path: "drive_c/windows", directoryHint: .isDirectory)
        let system32 = windows.appending(path: "system32", directoryHint: .isDirectory)
        let syswow64 = windows.appending(path: "syswow64", directoryHint: .isDirectory)
        for name in DLSS.coreNames {
            let leftover = syswow64.appending(path: name)
            if manager.fileExists(atPath: leftover.path) { try manager.removeItem(at: leftover) }
        }
        guard manager.fileExists(atPath: system32.path) else { return }

        for name in DLSS.coreNames {
            let destination = system32.appending(path: name)
            let source: URL? = switch backend {
            case .d3dmetal: GPTKImporter.windowsDirectory(of: engine).appending(path: name)
            case .dxmt: componentDirectory("DXMT", in: engine).appending(path: "x64/nvngx.dll")
            case .dxvk, .wined3d, .auto, nil: nil
            }
            if let source, manager.fileExists(atPath: source.path) {
                try install(source, at: destination, removingBuiltinMarker: backend == .dxmt)
            } else if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
        }
    }

    /// Wine's own copy of a DLL. Importing the Game Porting Toolkit replaces
    /// several builtin Direct3D DLLs with Apple's (the originals are kept in
    /// `wine-originals`). Only D3DMetal may use Apple's: DXVK paired with
    /// Apple's dxgi.dll crashed Steam's web helper (B24 in docs/SINOV.md).
    static func builtinDLL(_ name: String, architecture: String, engine: Engine, backend: GraphicsBackend) -> URL {
        let original = engine.directory.appending(path: "\(GPTKImporter.backupFolderName)/\(name)")
        if backend != .d3dmetal, architecture == "x86_64-windows", FileManager.default.fileExists(atPath: original.path) {
            return original
        }
        return engine.wineRoot.appending(path: "lib/wine/\(architecture)/\(name)")
    }

    /// The text Wine puts at offset 0x40 of its own DLLs. Wine loads a file
    /// that carries it from the engine's folder instead, whatever copy is in
    /// system32, so Wine's originals have to lose it to be used as placed.
    static let builtinMarker = Data("Wine builtin DLL".utf8)

    static func install(_ source: URL, at destination: URL, removingBuiltinMarker: Bool = false) throws {
        let manager = FileManager.default
        var data = try Data(contentsOf: source)
        let fromOriginals = source.deletingLastPathComponent().lastPathComponent == GPTKImporter.backupFolderName
        if fromOriginals || removingBuiltinMarker { data = withoutBuiltinMarker(data) }
        if manager.fileExists(atPath: destination.path) {
            if (try? Data(contentsOf: destination)) == data { return }
            try manager.removeItem(at: destination)
        }
        try data.write(to: destination)
    }

    static func withoutBuiltinMarker(_ data: Data) -> Data {
        guard data.count > 0x50, data.subdata(in: 0x40..<0x50) == builtinMarker else { return data }
        var data = data
        data.replaceSubrange(0x40..<0x50, with: Data(count: 16))
        return data
    }

    /// DLL overrides for a backend on an engine where Apple's D3DMetal has
    /// replaced Wine's own Direct3D DLLs. Other backends must not touch
    /// Apple's: Chromium (Steam, Electron apps) probes d3d12 and crashed its
    /// GPU process when Apple's d3d12/dxgi met DXVK (B24 in docs/SINOV.md).
    /// d3d12 is disabled and Wine's own dxgi/d3d11 are loaded from the bottle,
    /// as Whisky does.
    public static func overridesAvoidingD3DMetal(for backend: GraphicsBackend, engine: Engine) -> [String: String] {
        guard backend != .d3dmetal, capabilities(of: engine).d3dmetal else { return [:] }
        var overrides = ["d3d12": "d", "d3d12core": "d", "dxgi": "n,b"]
        if backend == .wined3d || backend == .auto {
            overrides["d3d11"] = "n,b"
            overrides["d3d10core"] = "n,b"
        }
        return overrides
    }
}

extension GraphicsBackend {
    public var displayName: String {
        switch self {
        case .auto: "Auto"
        case .d3dmetal: "D3DMetal"
        case .dxmt: "DXMT"
        case .dxvk: "DXVK"
        case .wined3d: "wined3d"
        }
    }
}

extension Graphics {
    /// Records which files `prepareLocal` placed in a folder, so they can be
    /// told apart from DLLs the program ships itself.
    static let localMarkerName = ".koprik-graphics"

    /// Puts a backend's DLLs next to a program, for when the bottle's shared
    /// `system32` has to stay on another backend. Files the program ships
    /// itself are never replaced.
    ///
    /// With `dlss` on DXMT its `nvapi64.dll` goes there too: the copy in
    /// system32 belongs to the other backend (Apple's builtin, when the Game
    /// Porting Toolkit is imported) and would answer the game's NVAPI calls.
    public static func prepareLocal(_ backend: GraphicsBackend, engine: Engine, directory: URL, dlss: Bool = false) throws {
        try clearLocal(in: directory)
        let component: URL? = switch backend {
        case .dxmt: engine.wineRoot.deletingLastPathComponent().appending(path: "DXMT/x64", directoryHint: .isDirectory)
        case .dxvk: engine.wineRoot.deletingLastPathComponent().appending(path: "DXVK/x64", directoryHint: .isDirectory)
        // The engine's own DLLs are what Wine falls back to anyway.
        case .d3dmetal, .auto: engine.wineRoot.appending(path: "lib/wine/x86_64-windows", directoryHint: .isDirectory)
        case .wined3d:
            FileManager.default.fileExists(atPath: engine.directory.appending(path: GPTKImporter.backupFolderName).path)
                ? engine.directory.appending(path: GPTKImporter.backupFolderName, directoryHint: .isDirectory)
                : engine.wineRoot.appending(path: "lib/wine/x86_64-windows", directoryHint: .isDirectory)
        }
        guard let component else { return }
        let manager = FileManager.default
        var placed: [String] = []
        // winemetal is the engine's bridge to Metal; the builtin copy in system32 is the one that matches it.
        for name in ["d3d9.dll", "d3d10core.dll", "d3d11.dll", "dxgi.dll"] {
            let source = component.appending(path: name)
            let destination = directory.appending(path: name)
            guard manager.fileExists(atPath: source.path), !manager.fileExists(atPath: destination.path) else { continue }
            try manager.copyItem(at: source, to: destination)
            placed.append(name)
        }
        if dlss, backend == .dxmt {
            let source = component.appending(path: "nvapi64.dll")
            let destination = directory.appending(path: "nvapi64.dll")
            if manager.fileExists(atPath: source.path), !manager.fileExists(atPath: destination.path) {
                try install(source, at: destination, removingBuiltinMarker: true)
                placed.append("nvapi64.dll")
            }
        }
        if !placed.isEmpty {
            try placed.joined(separator: "\n").write(to: directory.appending(path: localMarkerName), atomically: true, encoding: .utf8)
        }
    }

    /// Removes the DLLs `prepareLocal` placed, and only those.
    public static func clearLocal(in directory: URL) throws {
        let marker = directory.appending(path: localMarkerName)
        guard let list = try? String(contentsOf: marker, encoding: .utf8) else { return }
        for name in list.split(separator: "\n") where !name.contains("/") {
            try? FileManager.default.removeItem(at: directory.appending(path: String(name)))
        }
        try FileManager.default.removeItem(at: marker)
    }
}

import Foundation

/// Native libraries of an engine that cannot load on this Mac, because a
/// library they link to is not there.
///
/// An engine built against Homebrew that copies a library without what it
/// links to works on the machine that built it and nowhere else. Wine then
/// runs on without the feature, saying little or nothing: Ko'prik's own
/// engine 0.1.1 had no TrueType fonts, secure connections, controllers or
/// video on a user's Mac this way (docs/SINOV.md, B44).
public enum EngineHealth {
    /// What Wine does without when one of its libraries cannot load.
    public enum Feature: String, Sendable, CaseIterable {
        case fonts, secureConnections, controllers, media, vulkan

        /// In English, for the command-line tool.
        public var title: String {
            switch self {
            case .fonts: "TrueType fonts"
            case .secureConnections: "secure connections (HTTPS)"
            case .controllers: "game controllers"
            case .media: "video and audio in games"
            case .vulkan: "Vulkan (DXVK)"
            }
        }
    }

    public struct Problem: Sendable, Equatable {
        /// The engine's library that will not load, relative to its Wine folder.
        public var library: String
        /// What it links to that is missing.
        public var missing: String
        /// What Wine does without, when known.
        public var feature: Feature?
    }

    /// Every library of the engine's Wine that links to a file this Mac lacks.
    public static func problems(in engine: Engine) -> [Problem] {
        let root = engine.wineRoot.standardizedFileURL
        let manager = FileManager.default
        var files: [URL] = []
        for (folder, suffix) in [("lib", ".dylib"), ("lib/wine/x86_64-unix", ".so")] {
            let directory = root.appending(path: folder, directoryHint: .isDirectory)
            let names = (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
            files += names.filter { $0.hasSuffix(suffix) }.sorted().map { directory.appending(path: $0) }
        }
        let lib = root.appending(path: "lib", directoryHint: .isDirectory)
        return files.flatMap { file -> [Problem] in
            guard let links = MachO.links(of: file) else { return [] }
            let relative = String(file.path.dropFirst(root.path.count + 1))
            let linked = links.libraries
                .filter { !$0.weak && !exists($0.path, linkedFrom: file, rpaths: links.rpaths) }
                .map { Problem(library: relative, missing: $0.path, feature: feature(of: file.lastPathComponent)) }
            return linked + loadedAtRunTime(by: file, relative: relative)
                + openedByName(from: file, rpaths: links.rpaths, relative: relative, lib: lib)
        }
    }

    /// Libraries Wine opens by file name when it needs them rather than
    /// linking them, and what it does without each.
    static let namedAtRunTime: [(name: String, feature: Feature)] = [
        ("libfreetype.6.dylib", .fonts),
        ("libgnutls.30.dylib", .secureConnections),
        ("libSDL2-2.0.0.dylib", .controllers),
        ("libMoltenVK.dylib", .vulkan),
    ]

    /// dyld looks a bare file name up through the run paths of the library
    /// that asks for it, and Wine gives its own only `@loader_path/`, its
    /// x86_64-unix folder. winecx-gptk adds `@loader_path/../../`, the lib
    /// folder its libraries are in; Ko'prik's engine 0.1.1 did not, so
    /// FreeType went unfound even with everything it links present (B44).
    static func openedByName(from file: URL, rpaths: [String], relative: String, lib: URL) -> [Problem] {
        guard file.pathExtension == "so", let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return [] }
        let folder = file.deletingLastPathComponent().path
        let searched = rpaths.map {
            URL(fileURLWithPath: $0.replacingOccurrences(of: "@loader_path", with: folder)).standardizedFileURL.path
        } + ["/usr/lib"]
        let manager = FileManager.default
        return namedAtRunTime.compactMap { entry in
            guard data.range(of: Data(entry.name.utf8)) != nil,
                  !searched.contains(where: { manager.fileExists(atPath: $0 + "/" + entry.name) }) else { return nil }
            let shipped = manager.fileExists(atPath: lib.appending(path: entry.name).path)
            return Problem(
                library: relative,
                missing: shipped ? "\(entry.name) in lib/, which none of its run paths reaches" : "\(entry.name), opened by name",
                feature: entry.feature
            )
        }
    }

    /// Homebrew's SDL2 is now sdl2-compat, a shim that opens SDL3 when it
    /// starts rather than linking it, so its load commands look complete.
    /// Without SDL3 beside it Wine finds no controllers.
    static func loadedAtRunTime(by file: URL, relative: String) -> [Problem] {
        guard file.lastPathComponent.hasPrefix("libSDL2"),
              let data = try? Data(contentsOf: file, options: .alwaysMapped),
              data.range(of: Data("sdl2-compat".utf8)) != nil else { return [] }
        let folder = file.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard !names.contains(where: { $0.hasPrefix("libSDL3") }) else { return [] }
        return [Problem(library: relative, missing: "libSDL3.0.dylib (sdl2-compat opens it at run time)", feature: feature(of: file.lastPathComponent))]
    }

    /// The features the problems take away, each once, in order.
    public static func brokenFeatures(_ problems: [Problem]) -> [Feature] {
        var seen: Set<Feature> = []
        return problems.compactMap(\.feature).filter { seen.insert($0).inserted }
    }

    /// What a library of Wine's gives it, by the library's file name.
    static func feature(of fileName: String) -> Feature? {
        let name = fileName.lowercased()
        let features: [(fragments: [String], feature: Feature)] = [
            (["freetype"], .fonts),
            (["gnutls"], .secureConnections),
            (["sdl2", "sdl3"], .controllers),
            (["winegstreamer", "winedmo", "libgst", "libavcodec", "libavformat"], .media),
            (["moltenvk", "winevulkan"], .vulkan),
        ]
        return features.first { $0.fragments.contains(where: name.contains) }?.feature
    }

    /// Whether a library linked by its install name is on this Mac. The
    /// system's own libraries live in the dyld shared cache, not as files.
    static func exists(_ installName: String, linkedFrom file: URL, rpaths: [String]) -> Bool {
        let manager = FileManager.default
        let folder = file.deletingLastPathComponent().path
        func resolve(_ path: String) -> String {
            path.replacingOccurrences(of: "@loader_path", with: folder)
                .replacingOccurrences(of: "@executable_path", with: folder)
        }
        if installName.hasPrefix("/usr/lib/") || installName.hasPrefix("/System/") { return true }
        if installName.hasPrefix("@rpath/") {
            // Without a search path to check, the loader's own context decides; not counted.
            guard !rpaths.isEmpty else { return true }
            let leaf = installName.dropFirst("@rpath/".count)
            return rpaths.contains { manager.fileExists(atPath: resolve($0) + "/" + leaf) }
        }
        if installName.hasPrefix("@") || installName.hasPrefix("/") {
            return manager.fileExists(atPath: resolve(installName))
        }
        return true
    }
}

/// Reads the libraries a Mach-O binary links to from its load commands.
enum MachO {
    struct Library: Equatable {
        var path: String
        /// Linked weakly: the binary loads without it.
        var weak: Bool
    }

    struct Links: Equatable {
        var libraries: [Library]
        var rpaths: [String]
    }

    private static let magic64: UInt32 = 0xFEED_FACF
    private static let fatMagic: UInt32 = 0xCAFE_BABE
    private static let x86_64: UInt32 = 0x0100_0007
    private static let headerSize = 32

    /// The binary's linked libraries and run-path search folders, or nil when
    /// the file is not a 64-bit Mach-O. Of a universal binary, the Intel slice
    /// is read, which is the one Wine runs under Rosetta.
    static func links(of url: URL) -> Links? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        func read(at offset: UInt64, count: Int) -> Data? {
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        guard let start = read(at: 0, count: 8) else { return nil }
        var slice: UInt64 = 0
        if start.bigEndianUInt32(at: 0) == fatMagic {
            let count = Int(min(start.bigEndianUInt32(at: 4), 16))
            guard let table = read(at: 8, count: count * 20) else { return nil }
            let offsets = (0..<count).map { (cpu: table.bigEndianUInt32(at: $0 * 20), offset: table.bigEndianUInt32(at: $0 * 20 + 8)) }
            guard let chosen = offsets.first(where: { $0.cpu == x86_64 }) ?? offsets.first else { return nil }
            slice = UInt64(chosen.offset)
        }
        guard let header = read(at: slice, count: headerSize), header.littleEndianUInt32(at: 0) == magic64 else { return nil }
        let commandCount = Int(header.littleEndianUInt32(at: 16))
        let commandsSize = Int(header.littleEndianUInt32(at: 20))
        guard commandsSize < 1 << 24, let commands = read(at: slice + UInt64(headerSize), count: commandsSize) else { return nil }
        return parse(commands: commands, count: commandCount)
    }

    /// Load command numbers (mach-o/loader.h).
    private static let loadDylib: UInt32 = 0xC
    private static let loadWeakDylib: UInt32 = 0x8000_0018
    private static let reexportDylib: UInt32 = 0x8000_001F
    private static let loadUpwardDylib: UInt32 = 0x8000_0023
    private static let rpath: UInt32 = 0x8000_001C

    static func parse(commands: Data, count: Int) -> Links {
        var links = Links(libraries: [], rpaths: [])
        var offset = 0
        for _ in 0..<count {
            guard offset + 8 <= commands.count else { break }
            let command = commands.littleEndianUInt32(at: offset)
            let size = Int(commands.littleEndianUInt32(at: offset + 4))
            guard size >= 8, offset + size <= commands.count else { break }
            // Both dylib_command and rpath_command keep their string's offset right after cmd and cmdsize.
            func string() -> String? {
                guard size >= 12 else { return nil }
                let start = offset + Int(commands.littleEndianUInt32(at: offset + 8))
                guard start < offset + size else { return nil }
                let base = commands.startIndex
                let bytes = commands[(base + start)..<(base + offset + size)].prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }
            switch command {
            case loadDylib, reexportDylib, loadUpwardDylib, loadWeakDylib:
                if let path = string() { links.libraries.append(Library(path: path, weak: command == loadWeakDylib)) }
            case rpath:
                if let path = string() { links.rpaths.append(path) }
            default:
                break
            }
            offset += size
        }
        return links
    }
}

extension Data {
    func littleEndianUInt32(at offset: Int) -> UInt32 {
        let start = startIndex + offset
        return self[start..<(start + 4)].reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    func bigEndianUInt32(at offset: Int) -> UInt32 {
        let start = startIndex + offset
        return self[start..<(start + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }
}

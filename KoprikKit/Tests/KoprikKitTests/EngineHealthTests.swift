import Foundation
import Testing
@testable import KoprikKit

@Suite struct EngineHealthTests {
    /// A minimal 64-bit Intel Mach-O whose load commands link `libraries`.
    private func machO(linking libraries: [String], weak: [String] = [], rpaths: [String] = []) -> Data {
        func words(_ values: [UInt32]) -> Data {
            values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        }
        // dylib_command is six words before its name, rpath_command three.
        func command(_ number: UInt32, _ string: String, wordsBefore: Int) -> Data {
            var name = Array(string.utf8) + [0]
            while (wordsBefore * 4 + name.count) % 8 != 0 { name.append(0) }
            let size = UInt32(wordsBefore * 4 + name.count)
            return words([number, size, UInt32(wordsBefore * 4)] + Array(repeating: 0, count: wordsBefore - 3)) + Data(name)
        }
        let commands = libraries.map { command(0xC, $0, wordsBefore: 6) }
            + weak.map { command(0x8000_0018, $0, wordsBefore: 6) }
            + rpaths.map { command(0x8000_001C, $0, wordsBefore: 3) }
        let body = commands.reduce(Data(), +)
        return words([0xFEED_FACF, 0x0100_0007, 3, 6, UInt32(commands.count), UInt32(body.count), 0, 0]) + body
    }

    @Test func readsLinkedLibrariesAndSearchPaths() throws {
        let scratch = try Scratch()
        let file = scratch.root.appending(path: "lib.dylib")
        try machO(linking: ["/usr/lib/libSystem.B.dylib", "@rpath/libpng16.16.dylib"], weak: ["/opt/x/libweak.dylib"], rpaths: ["@loader_path/.."])
            .write(to: file)
        let links = try #require(MachO.links(of: file))
        #expect(links.libraries == [
            MachO.Library(path: "/usr/lib/libSystem.B.dylib", weak: false),
            MachO.Library(path: "@rpath/libpng16.16.dylib", weak: false),
            MachO.Library(path: "/opt/x/libweak.dylib", weak: true),
        ])
        #expect(links.rpaths == ["@loader_path/.."])
        #expect(MachO.links(of: scratch.root.appending(path: "missing")) == nil)
        try Data("#!/bin/sh\n".utf8).write(to: scratch.root.appending(path: "script"))
        #expect(MachO.links(of: scratch.root.appending(path: "script")) == nil)
    }

    @Test func readsTheIntelSliceOfARealBinary() throws {
        let links = try #require(MachO.links(of: URL(fileURLWithPath: "/bin/ls")))
        #expect(links.libraries.contains { $0.path == "/usr/lib/libSystem.B.dylib" })
    }

    /// Ko'prik's engine 0.1.1 shipped FreeType and GStreamer linked to
    /// Homebrew's folders on the machine that built it (docs/SINOV.md, B44).
    @Test func findsLibrariesLinkedToFilesThatAreMissing() async throws {
        let scratch = try Scratch()
        let engine = try await scratch.installFakeEngine()
        let lib = engine.wineRoot.appending(path: "lib", directoryHint: .isDirectory)
        let unix = lib.appending(path: "wine/x86_64-unix", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unix, withIntermediateDirectories: true)

        try machO(linking: ["/usr/lib/libSystem.B.dylib", "@loader_path/libpng16.16.dylib"]).write(to: lib.appending(path: "libfreetype.6.dylib"))
        try machO(linking: ["/usr/lib/libSystem.B.dylib"]).write(to: lib.appending(path: "libok.dylib"))
        try machO(linking: ["/nonexistent/opt/gstreamer/lib/libgstreamer-1.0.0.dylib"], weak: ["/nonexistent/libweak.dylib"])
            .write(to: unix.appending(path: "winegstreamer.so"))
        try machO(linking: ["@loader_path/../../libok.dylib", "@rpath/libok.dylib"], rpaths: ["@loader_path/../.."])
            .write(to: unix.appending(path: "fine.so"))

        let problems = EngineHealth.problems(in: engine)
        #expect(problems == [
            EngineHealth.Problem(library: "lib/libfreetype.6.dylib", missing: "@loader_path/libpng16.16.dylib", feature: .fonts),
            EngineHealth.Problem(
                library: "lib/wine/x86_64-unix/winegstreamer.so",
                missing: "/nonexistent/opt/gstreamer/lib/libgstreamer-1.0.0.dylib",
                feature: .media
            ),
        ])
        #expect(EngineHealth.brokenFeatures(problems + problems) == [.fonts, .media])
    }

    /// Wine opens FreeType by name through the run paths of win32u.so; with
    /// only `@loader_path/` it never looks in lib/ (koprik-0.1.1, B44).
    @Test func aLibraryOpenedByNameMustBeOnARunPath() async throws {
        let scratch = try Scratch()
        let engine = try await scratch.installFakeEngine()
        let lib = engine.wineRoot.appending(path: "lib", directoryHint: .isDirectory)
        let unix = lib.appending(path: "wine/x86_64-unix", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unix, withIntermediateDirectories: true)
        try machO(linking: ["/usr/lib/libSystem.B.dylib"]).write(to: lib.appending(path: "libfreetype.6.dylib"))
        let win32u = unix.appending(path: "win32u.so")

        try (machO(linking: [], rpaths: ["@loader_path/"]) + Data("\0libfreetype.6.dylib\0".utf8)).write(to: win32u)
        let problems = EngineHealth.problems(in: engine)
        #expect(problems.map(\.library) == ["lib/wine/x86_64-unix/win32u.so"])
        #expect(EngineHealth.brokenFeatures(problems) == [.fonts])

        try (machO(linking: [], rpaths: ["@loader_path/", "@loader_path/../../"]) + Data("\0libfreetype.6.dylib\0".utf8)).write(to: win32u)
        #expect(EngineHealth.problems(in: engine).isEmpty)
    }

    /// Homebrew's SDL2 is the sdl2-compat shim, which opens SDL3 at run time.
    @Test func sdl2CompatWithoutSDL3IsBroken() async throws {
        let scratch = try Scratch()
        let engine = try await scratch.installFakeEngine()
        let lib = engine.wineRoot.appending(path: "lib", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        try (machO(linking: ["/usr/lib/libSystem.B.dylib"]) + Data("sdl2-compat: hint".utf8)).write(to: lib.appending(path: "libSDL2-2.0.0.dylib"))

        let problems = EngineHealth.problems(in: engine)
        #expect(problems.map(\.library) == ["lib/libSDL2-2.0.0.dylib"])
        #expect(EngineHealth.brokenFeatures(problems) == [.controllers])

        try machO(linking: ["/usr/lib/libSystem.B.dylib"]).write(to: lib.appending(path: "libSDL3.0.dylib"))
        #expect(EngineHealth.problems(in: engine).isEmpty)
    }
}

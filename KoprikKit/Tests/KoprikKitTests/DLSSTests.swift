import Foundation
import Testing
@testable import KoprikKit

/// DLSS on MetalFX: which backend can take it, which files go where, and
/// how the Game Porting Toolkit is made ready for it.
@Suite struct DLSSTests {
    private let marker = Graphics.builtinMarker

    /// A PE-shaped file: 0x40 bytes of header, then Wine's builtin marker
    /// when `builtin`, then `tag` so files can be told apart.
    private func dll(_ tag: String, builtin: Bool) -> Data {
        var data = Data(count: 0x40)
        data.append(builtin ? marker : Data(count: 16))
        data.append(Data(tag.utf8))
        return data
    }

    private func tag(of data: Data?) -> String? {
        guard let data, data.count > 0x50 else { return nil }
        return String(decoding: data.subdata(in: 0x50..<data.count), as: UTF8.self)
    }

    private func isMarked(_ data: Data?) -> Bool {
        guard let data, data.count > 0x50 else { return false }
        return data.subdata(in: 0x40..<0x50) == marker
    }

    /// An engine laid out like winecx-gptk, optionally with the Game Porting Toolkit imported.
    /// It has no `ntdll.so`, so `GameBundle.build` stops early and never
    /// registers a throwaway bundle with Launch Services.
    private func makeEngine(_ scratch: Scratch, gptk: Bool, appleNGX: Bool = true) throws -> Engine {
        let libraries = scratch.root.appending(path: "engine/Libraries", directoryHint: .isDirectory)
        var files: [String: Data] = [
            "Wine/lib/wine/x86_64-unix/winemetal.so": Data("winemetal".utf8),
            "Wine/lib/wine/x86_64-windows/d3d11.dll": dll("builtin-d3d11", builtin: true),
            "Wine/lib/wine/x86_64-windows/winemetal.dll": dll("builtin-winemetal", builtin: true),
            "DXMT/x64/d3d11.dll": dll("dxmt-d3d11", builtin: false),
            "DXMT/x64/winemetal.dll": dll("dxmt-winemetal", builtin: true),
            "DXMT/x64/nvapi64.dll": dll("dxmt-nvapi64", builtin: true),
            "DXMT/x64/nvngx.dll": dll("dxmt-nvngx", builtin: true),
        ]
        if gptk {
            files["Wine/lib/external/libd3dshared.dylib"] = Data("shared".utf8)
            files["Wine/lib/external/D3DMetal.framework/D3DMetal"] = Data("framework".utf8)
            files["Wine/lib/wine/x86_64-windows/nvapi64.dll"] = dll("apple-nvapi64 D3DMetalDLLsBase", builtin: true)
            if appleNGX {
                files["Wine/lib/wine/x86_64-windows/\(DLSS.appleCoreName)"] = dll("apple-nvngx D3DMetalDLLsBase", builtin: true)
            }
        }
        for (path, content) in files {
            let url = libraries.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url)
        }
        return Engine(
            manifest: EngineManifest(id: "e", name: "E", source: .winecxGPTK(tag: "t"), d3dmetalCapable: true, wineRoot: "Libraries/Wine"),
            directory: scratch.root.appending(path: "engine", directoryHint: .isDirectory)
        )
    }

    private func makePrefix(_ scratch: Scratch) throws -> URL {
        let prefix = scratch.root.appending(path: "prefix", directoryHint: .isDirectory)
        for folder in ["system32", "syswow64"] {
            try FileManager.default.createDirectory(at: prefix.appending(path: "drive_c/windows/\(folder)"), withIntermediateDirectories: true)
        }
        return prefix
    }

    private func system32(_ name: String, in prefix: URL) -> Data? {
        try? Data(contentsOf: prefix.appending(path: "drive_c/windows/system32/\(name)"))
    }

    @Test func capabilitiesFollowTheFilesTheEngineHas() throws {
        let scratch = try Scratch()
        let plain = Graphics.capabilities(of: try makeEngine(scratch, gptk: false))
        #expect(plain.dxmtDLSS)
        #expect(!plain.d3dmetalDLSS)

        let other = try Scratch()
        let withToolkit = Graphics.capabilities(of: try makeEngine(other, gptk: true))
        #expect(withToolkit.d3dmetalDLSS)

        let old = try Scratch()
        #expect(!Graphics.capabilities(of: try makeEngine(old, gptk: true, appleNGX: false)).d3dmetalDLSS)
    }

    @Test func decisionsExplainWhyDLSSIsOrIsNotUsed() throws {
        let scratch = try Scratch()
        let engine = try makeEngine(scratch, gptk: false)
        #expect(DLSS.decide(requested: nil, backend: .dxmt, engine: engine) == nil)
        #expect(DLSS.decide(requested: false, backend: .dxmt, engine: engine) == nil)
        #expect(DLSS.decide(requested: true, backend: .dxmt, engine: engine)?.active == true)

        let onDXVK = DLSS.decide(requested: true, backend: .dxvk, engine: engine)
        #expect(onDXVK?.active == false)
        #expect(onDXVK?.reason.contains("D3DMetal or DXMT") == true)

        let noToolkit = DLSS.decide(requested: true, backend: .d3dmetal, engine: engine)
        #expect(noToolkit?.active == false)
        #expect(noToolkit?.reason.contains(DLSS.appleCoreName) == true)
    }

    @Test func installingDLSSMakesAppleNGXLoadableUnderNVIDIAsNames() throws {
        let scratch = try Scratch()
        let engine = try makeEngine(scratch, gptk: true)
        #expect(try GPTKImporter.installDLSS(in: engine))

        let windows = GPTKImporter.windowsDirectory(of: engine)
        let unix = GPTKImporter.unixDirectory(of: engine)
        for name in DLSS.coreNames {
            #expect(tag(of: try? Data(contentsOf: windows.appending(path: name))) == "apple-nvngx D3DMetalDLLsBase")
        }
        for bridge in ["nvngx.so", "_nvngx.so", "nvapi64.so"] {
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: unix.appending(path: bridge).path)
            #expect(target == "../../external/libd3dshared.dylib")
        }
        // Nothing left to do the second time, so the Game Mode bundle is not rebuilt for nothing.
        #expect(try !GPTKImporter.installDLSS(in: engine))
    }

    @Test func installingDLSSWithoutAppleNGXDoesNothing() throws {
        let scratch = try Scratch()
        let engine = try makeEngine(scratch, gptk: true, appleNGX: false)
        #expect(try !GPTKImporter.installDLSS(in: engine))
        #expect(!FileManager.default.fileExists(atPath: GPTKImporter.windowsDirectory(of: engine).appending(path: "nvngx.dll").path))
    }

    @Test func d3dmetalGetsAppleBuiltinsAndLosesThemWhenDLSSIsOff() throws {
        let scratch = try Scratch()
        let engine = try makeEngine(scratch, gptk: true)
        let prefix = try makePrefix(scratch)
        try GPTKImporter.installDLSS(in: engine)

        try Graphics.prepare(.d3dmetal, engine: engine, prefix: prefix, dlss: true)
        for name in DLSS.coreNames {
            let placed = system32(name, in: prefix)
            #expect(tag(of: placed) == "apple-nvngx D3DMetalDLLsBase")
            // The marker stays: Wine then loads the engine's copy, beside its Unix half.
            #expect(isMarked(placed))
        }
        #expect(tag(of: system32("nvapi64.dll", in: prefix)) == "apple-nvapi64 D3DMetalDLLsBase")

        try Graphics.prepare(.d3dmetal, engine: engine, prefix: prefix)
        for name in DLSS.coreNames { #expect(system32(name, in: prefix) == nil) }
    }

    @Test func dxmtsNvidiaDLLsArePlacedAsOrdinaryWindowsDLLs() throws {
        let scratch = try Scratch()
        // With the toolkit imported, so the engine has Apple's nvapi64 for Wine to wrongly prefer.
        let engine = try makeEngine(scratch, gptk: true)
        let prefix = try makePrefix(scratch)

        try Graphics.prepare(.dxmt, engine: engine, prefix: prefix, dlss: true)
        let nvapi = system32("nvapi64.dll", in: prefix)
        #expect(tag(of: nvapi) == "dxmt-nvapi64")
        #expect(!isMarked(nvapi))
        for name in DLSS.coreNames {
            #expect(tag(of: system32(name, in: prefix)) == "dxmt-nvngx")
            #expect(!isMarked(system32(name, in: prefix)))
        }
        // winemetal keeps its marker: the engine's copy matches its Unix half.
        #expect(isMarked(system32("winemetal.dll", in: prefix)))
        // DLSS is 64-bit only.
        #expect(!FileManager.default.fileExists(atPath: prefix.appending(path: "drive_c/windows/syswow64/nvngx.dll").path))
    }

    @Test func aGameBesideAnotherBackendGetsDXMTsNVAPIInItsFolder() throws {
        let scratch = try Scratch()
        let engine = try makeEngine(scratch, gptk: true)
        let folder = scratch.root.appending(path: "game", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        try Graphics.prepareLocal(.dxmt, engine: engine, directory: folder, dlss: true)
        let local = try? Data(contentsOf: folder.appending(path: "nvapi64.dll"))
        #expect(tag(of: local) == "dxmt-nvapi64")
        #expect(!isMarked(local))

        try Graphics.clearLocal(in: folder)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "nvapi64.dll").path))
    }

    @Test func removingTheToolkitTakesAwayWhatItAdded() async throws {
        let scratch = try Scratch()
        let engine = try makeEngine(scratch, gptk: true)
        try GPTKImporter.installDLSS(in: engine)
        try await GPTKImporter.remove(from: engine)

        let windows = GPTKImporter.windowsDirectory(of: engine)
        let manager = FileManager.default
        for name in [DLSS.appleCoreName, "nvapi64.dll"] + DLSS.coreNames {
            #expect(!manager.fileExists(atPath: windows.appending(path: name).path), "\(name) should be gone")
        }
        for bridge in ["nvngx.so", "_nvngx.so", "nvapi64.so"] {
            #expect((try? manager.destinationOfSymbolicLink(atPath: GPTKImporter.unixDirectory(of: engine).appending(path: bridge).path)) == nil)
        }
        // Wine's own files stay.
        #expect(manager.fileExists(atPath: windows.appending(path: "d3d11.dll").path))
    }

    @Test func ngxIsPointedAtSystem32() {
        #expect(DLSS.registryCommand == [
            "reg", "add", #"HKLM\Software\NVIDIA Corporation\Global\NGXCore"#,
            "/v", "FullPath", "/t", "REG_SZ", "/d", #"C:\Windows\System32"#, "/f",
        ])
    }
}

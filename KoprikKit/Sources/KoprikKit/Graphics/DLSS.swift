import Foundation

/// Whether a launch hands DLSS to MetalFX, and why.
public struct DLSSDecision: Sendable, Equatable {
    public var active: Bool
    public var reason: String
}

/// Runs a game's NVIDIA DLSS on Apple's MetalFX.
///
/// A game reaches DLSS through NVIDIA's NGX library (`nvngx.dll`), after
/// asking DXGI and NVAPI (`nvapi64.dll`) whether the GPU is an NVIDIA RTX.
/// There is no NVIDIA GPU or driver on a Mac, so the Direct3D translation
/// layer answers in NVIDIA's place and does the work with MetalFX:
///
/// - **D3DMetal** (Game Porting Toolkit), Direct3D 11 and 12:
///   `D3DM_ENABLE_METALFX=1`. Apple ships the NGX side as
///   `nvngx-on-metalfx.dll`, a Wine builtin whose Unix half is
///   `libd3dshared.dylib`; `GPTKImporter.installDLSS` installs it under the
///   names games load. D3DMetal 4.0b3 also contains DLSS frame generation
///   (`nvngx_dlssg.dll` on MetalFX frame interpolation) and ray
///   reconstruction (`nvngx_dlssd.dll`); the game offers those itself.
/// - **DXMT**, Direct3D 11 only: `DXMT_ENABLE_NVEXT=1` turns on its NVIDIA
///   extensions (without it its `nvapi64.dll` and `nvngx.dll` refuse to
///   load). Super Resolution runs on the MetalFX temporal scaler.
///
/// The game decides the rest: DLSS has to be switched on in its own menu,
/// and its mode (Quality 1.5x, Balanced 1.72x, Performance 2x, Ultra
/// Performance 3x, DLAA 1x) becomes the MetalFX input size. The variables
/// and file names were read from the DXMT 0.80 and D3DMetal 4.0b3 binaries;
/// see docs/DLSS.md.
public enum DLSS {
    /// The names NVIDIA's NGX loader takes the core library by. NVIDIA's
    /// driver ships `_nvngx.dll`, older ones `nvngx.dll`; DXVK-NVAPI and
    /// Proton place both in system32, and so does Ko'prik.
    static let coreNames = ["nvngx.dll", "_nvngx.dll"]

    /// Apple's NGX replacement as the Game Porting Toolkit ships it.
    static let appleCoreName = "nvngx-on-metalfx.dll"

    /// Where NGX reads the folder of its core library from.
    static let registryKey = #"HKLM\Software\NVIDIA Corporation\Global\NGXCore"#
    static let registryValue = "FullPath"
    static let coreFolder = #"C:\Windows\System32"#

    /// Decides whether DLSS goes to MetalFX on `backend`. `nil` when the
    /// settings do not ask for it.
    public static func decide(requested: Bool?, backend: GraphicsBackend, engine: Engine) -> DLSSDecision? {
        guard requested == true else { return nil }
        let capabilities = Graphics.capabilities(of: engine)
        switch backend {
        case .d3dmetal:
            if capabilities.d3dmetalDLSS {
                return DLSSDecision(active: true, reason: "DLSS runs on MetalFX through D3DMetal. Turn DLSS on in the game's settings.")
            }
            return DLSSDecision(active: false, reason: "The imported Game Porting Toolkit has no \(appleCoreName). Import version 2 or newer for DLSS.")
        case .dxmt:
            if capabilities.dxmtDLSS {
                return DLSSDecision(active: true, reason: "DLSS runs on the MetalFX temporal scaler through DXMT (Direct3D 11). Turn DLSS on in the game's settings.")
            }
            return DLSSDecision(active: false, reason: "This engine's DXMT has no nvngx.dll and nvapi64.dll, so it cannot take DLSS.")
        case .dxvk, .wined3d, .auto:
            return DLSSDecision(active: false, reason: "DLSS needs D3DMetal or DXMT, and this program runs on \(backend.displayName).")
        }
    }

    /// Variables that make the backend stand in for an NVIDIA GPU.
    static func environment(for backend: GraphicsBackend) -> [String: String] {
        switch backend {
        case .d3dmetal: ["D3DM_ENABLE_METALFX": "1"]
        case .dxmt: ["DXMT_ENABLE_NVEXT": "1"]
        case .auto, .dxvk, .wined3d: [:]
        }
    }

    /// Load order for the NVIDIA libraries. D3DMetal's are Wine builtins
    /// that live in the engine (their Unix half is found from there); DXMT's
    /// are placed in system32 as ordinary Windows DLLs by `Graphics.prepare`.
    static func dllOverrides(for backend: GraphicsBackend) -> [String: String] {
        let libraries = ["nvapi64", "nvngx", "_nvngx"]
        switch backend {
        case .d3dmetal: return Dictionary(uniqueKeysWithValues: libraries.map { ($0, "b,n") })
        case .dxmt: return Dictionary(uniqueKeysWithValues: libraries.map { ($0, "n,b") })
        case .auto, .dxvk, .wined3d: return [:]
        }
    }

    /// The `reg` command that points NGX at system32, where the core library is placed.
    static var registryCommand: [String] {
        ["reg", "add", registryKey, "/v", registryValue, "/t", "REG_SZ", "/d", coreFolder, "/f"]
    }
}

import Foundation
import Testing
@testable import KoprikKit

@Suite struct WineEnvironmentTests {
    let prefix = URL(fileURLWithPath: "/bottles/b/prefix", isDirectory: true)
    let host = ["PATH": "/usr/bin:/bin", "HOME": "/Users/me"]

    private func build(_ settings: LaunchSettings, engine: Engine = sampleEngine(), host: [String: String]? = nil) -> [String: String] {
        WineEnvironment.build(engine: engine, prefix: prefix, settings: settings, host: host ?? self.host)
    }

    @Test func setsPrefixDebugLevelAndPutsEngineFirstOnPath() {
        let environment = build(LaunchSettings())
        #expect(environment["WINEPREFIX"] == "/bottles/b/prefix")
        #expect(environment["WINEDEBUG"] == "fixme-all")
        #expect(environment["PATH"] == "/engines/sample/Wine/bin:/usr/bin:/bin")
        #expect(environment["HOME"] == "/Users/me")
    }

    @Test func plainSettingsAddNoTuningVariables() {
        let environment = build(LaunchSettings())
        for key in ["WINEESYNC", "WINEMSYNC", "MTL_HUD_ENABLED", "MTL_HUD_LOG_ENABLED", "DXVK_HUD", "D3DM_SUPPORT_DXR"] {
            #expect(environment[key] == nil, "\(key) should be unset")
        }
    }

    @Test func aLanguageSetsTheLocaleWineTakesTheCodePageFrom() {
        let environment = build(LaunchSettings(language: "ru_RU"))
        #expect(environment["LANG"] == "ru_RU.UTF-8")
        #expect(environment["LC_ALL"] == "ru_RU.UTF-8")
        #expect(build(LaunchSettings())["LC_ALL"] == nil)
        // A program's own choice wins over the bottle's.
        let layered = LaunchSettings.resolve([LaunchSettings(language: "ja_JP"), LaunchSettings(language: "ru_RU")])
        #expect(layered.language == "ru_RU")
    }

    @Test func msyncAlsoSetsEsyncBecauseD3DMetalChecksIt() {
        let environment = build(LaunchSettings(sync: .msync))
        #expect(environment["WINEMSYNC"] == "1")
        #expect(environment["WINEESYNC"] == "1")
    }

    @Test func esyncAloneDoesNotSetMsync() {
        let environment = build(LaunchSettings(sync: .esync))
        #expect(environment["WINEESYNC"] == "1")
        #expect(environment["WINEMSYNC"] == nil)
    }

    @Test func dxvkAndDxmtRouteDirect3DThroughDllOverrides() {
        #expect(build(LaunchSettings(backend: .dxvk))["WINEDLLOVERRIDES"] == "d3d10core,d3d11,d3d9,dxgi=n,b;nvapi64,powershell.exe=d")
        #expect(build(LaunchSettings(backend: .dxmt))["WINEDLLOVERRIDES"] == "d3d10core,d3d11,dxgi=n,b;nvapi64,powershell.exe=d;winemetal=b")
        #expect(build(LaunchSettings(backend: .d3dmetal))["WINEDLLOVERRIDES"] == "nvapi64,powershell.exe=d")
    }

    @Test func userDllOverridesWinAndAreGroupedByLoadOrder() {
        let settings = LaunchSettings(backend: .dxmt, dllOverrides: ["dxgi": "b", "mscoree": "d"])
        #expect(build(settings)["WINEDLLOVERRIDES"] == "d3d10core,d3d11=n,b;dxgi,winemetal=b;mscoree,nvapi64,powershell.exe=d")
    }

    @Test func togglesMapToTheirVariables() {
        let environment = build(LaunchSettings(
            metalHUD: true, dxvkHUD: .partial, dxvkAsync: true, advertiseAVX: true, raytracing: true
        ))
        #expect(environment["MTL_HUD_ENABLED"] == "1")
        #expect(environment["MTL_HUD_LOG_ENABLED"] == "1")
        #expect(environment["DXVK_HUD"] == "devinfo,fps,frametimes")
        #expect(environment["DXVK_ASYNC"] == "1")
        #expect(environment["ROSETTA_ADVERTISE_AVX"] == "1")
        #expect(environment["D3DM_SUPPORT_DXR"] == "1")
    }

    @Test func hudOffAndFalseTogglesStayUnset() {
        let environment = build(LaunchSettings(metalHUD: false, dxvkHUD: .off, raytracing: false))
        #expect(environment["MTL_HUD_ENABLED"] == nil)
        #expect(environment["MTL_HUD_LOG_ENABLED"] == nil)
        #expect(environment["DXVK_HUD"] == nil)
        #expect(environment["D3DM_SUPPORT_DXR"] == nil)
    }

    @Test func userEnvironmentOverridesEveryRule() {
        let settings = LaunchSettings(sync: .msync, environment: ["WINEDEBUG": "+seh", "WINEMSYNC": "0", "MY_FLAG": "x"])
        let environment = build(settings)
        #expect(environment["WINEDEBUG"] == "+seh")
        #expect(environment["WINEMSYNC"] == "0")
        #expect(environment["MY_FLAG"] == "x")
    }

    @Test func hostWineVariablesAreNotInherited() {
        let polluted = host.merging([
            "WINEPREFIX": "/elsewhere", "WINEDLLOVERRIDES": "x=n", "WINEESYNC": "1", "DXVK_HUD": "full",
            "NoDefaultCurrentDirectoryInExePath": "1",
        ]) { $1 }
        let environment = build(LaunchSettings(), host: polluted)
        #expect(environment["WINEPREFIX"] == "/bottles/b/prefix")
        #expect(environment["WINEDLLOVERRIDES"] == "nvapi64,powershell.exe=d")
        #expect(environment["WINEESYNC"] == nil)
        #expect(environment["DXVK_HUD"] == nil)
        #expect(environment["NoDefaultCurrentDirectoryInExePath"] == nil)
    }

    @Test func shellExportsQuoteValuesAndCanBeFiltered() {
        let text = WineEnvironment.shellExports(["B": "it's", "A": "1", "C": "skip"], onlyKeys: ["A", "B"])
        #expect(text == "export A='1'\nexport B='it'\\''s'")
    }
}

@Suite struct LaunchSettingsTests {
    @Test func laterLayersOverrideOnlyWhatTheySet() {
        let resolved = LaunchSettings.resolve([
            LaunchSettings(backend: .dxmt, sync: .msync, metalHUD: false),
            LaunchSettings(backend: .d3dmetal),
            LaunchSettings(metalHUD: true),
        ])
        #expect(resolved.backend == .d3dmetal)
        #expect(resolved.sync == .msync)
        #expect(resolved.metalHUD == true)
    }

    @Test func dictionariesMergeKeyByKey() {
        let resolved = LaunchSettings.resolve([
            LaunchSettings(environment: ["A": "1", "B": "1"], dllOverrides: ["x": "n"]),
            LaunchSettings(environment: ["B": "2"]),
        ])
        #expect(resolved.environment == ["A": "1", "B": "2"])
        #expect(resolved.dllOverrides == ["x": "n"])
    }

    @Test func emptyLayersLeaveDictionariesNil() {
        #expect(LaunchSettings.resolve([LaunchSettings(), LaunchSettings()]).environment == nil)
    }

    @Test func onlyCrossOverDerivedEnginesDefaultToMsync() {
        #expect(sampleEngine(source: .winecxGPTK(tag: "runtime-v4.8.3")).defaultSettings.sync == .msync)
        #expect(sampleEngine(source: .gcenx(channel: .devel, tag: "11.21")).defaultSettings.sync == nil)
    }

    @Test func surviveAJSONRoundTrip() throws {
        let original = LaunchSettings(backend: .dxvk, sync: .esync, dxvkHUD: .fps, environment: ["K": "V"])
        let decoded = try JSONDecoder().decode(LaunchSettings.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
    }
}

@Suite struct FrameRateAndUpscalingTests {
    private let engine = sampleEngine()

    @Test func dxmtGetsItsSettingsThroughOneVariable() {
        let environment = WineEnvironment.build(
            engine: engine, prefix: URL(fileURLWithPath: "/p"),
            settings: LaunchSettings(maxFrameRate: 120, metalFXUpscale: 1.5), host: [:]
        )
        #expect(environment["DXMT_CONFIG"] == "d3d11.preferredMaxFrameRate = 120;d3d11.metalSpatialUpscaleFactor = 1.5")
        #expect(environment["DXMT_METALFX_SPATIAL_SWAPCHAIN"] == "1")
    }

    @Test func zeroAndOneMeanOff() {
        let environment = WineEnvironment.build(
            engine: engine, prefix: URL(fileURLWithPath: "/p"),
            settings: LaunchSettings(maxFrameRate: 0, metalFXUpscale: 1), host: [:]
        )
        #expect(environment["DXMT_CONFIG"] == nil)
        #expect(environment["DXMT_METALFX_SPATIAL_SWAPCHAIN"] == nil)
    }

    @Test func aProgramCapOverridesTheBottle() {
        let resolved = LaunchSettings.resolve([LaunchSettings(maxFrameRate: 60), LaunchSettings(maxFrameRate: 0)])
        #expect(resolved.maxFrameRate == 0)
    }
}

@Suite struct DLSSEnvironmentTests {
    private let engine = sampleEngine()

    private func build(_ settings: LaunchSettings, host: [String: String] = [:]) -> [String: String] {
        WineEnvironment.build(engine: engine, prefix: URL(fileURLWithPath: "/p"), settings: settings, host: host)
    }

    @Test func d3dmetalStandsInForAnNvidiaGPUAndLoadsAppleBuiltins() {
        let environment = build(LaunchSettings(backend: .d3dmetal, dlss: true))
        #expect(environment["D3DM_ENABLE_METALFX"] == "1")
        #expect(environment["DXMT_ENABLE_NVEXT"] == nil)
        #expect(environment["WINEDLLOVERRIDES"] == "_nvngx,nvapi64,nvngx=b,n;powershell.exe=d")
    }

    @Test func dxmtTurnsOnItsNvidiaExtensionsAndLoadsItsOwnDLLs() {
        let environment = build(LaunchSettings(backend: .dxmt, dlss: true))
        #expect(environment["DXMT_ENABLE_NVEXT"] == "1")
        #expect(environment["D3DM_ENABLE_METALFX"] == nil)
        #expect(environment["WINEDLLOVERRIDES"] == "_nvngx,d3d10core,d3d11,dxgi,nvapi64,nvngx=n,b;powershell.exe=d;winemetal=b")
    }

    @Test func dlssReplacesSpatialUpscalingOnDXMT() {
        let environment = build(LaunchSettings(backend: .dxmt, maxFrameRate: 60, metalFXUpscale: 2, dlss: true))
        #expect(environment["DXMT_METALFX_SPATIAL_SWAPCHAIN"] == nil)
        #expect(environment["DXMT_CONFIG"] == "d3d11.preferredMaxFrameRate = 60")
    }

    @Test func otherBackendsAndDLSSOffAddNothing() {
        for settings in [LaunchSettings(backend: .dxvk, dlss: true), LaunchSettings(backend: .d3dmetal), LaunchSettings(backend: .dxmt, dlss: false)] {
            let environment = build(settings)
            #expect(environment["D3DM_ENABLE_METALFX"] == nil)
            #expect(environment["DXMT_ENABLE_NVEXT"] == nil)
            #expect(environment["WINEDLLOVERRIDES"]?.contains("nvngx") != true)
            // No NVIDIA GPU without DLSS, so no NVAPI either.
            #expect(environment["WINEDLLOVERRIDES"]?.contains("nvapi64,powershell.exe=d") == true)
        }
    }

    @Test func theMacsOwnVariablesCannotSwitchItOn() {
        let environment = build(LaunchSettings(backend: .d3dmetal), host: ["D3DM_ENABLE_METALFX": "1", "DXMT_ENABLE_NVEXT": "1"])
        #expect(environment["D3DM_ENABLE_METALFX"] == nil)
        #expect(environment["DXMT_ENABLE_NVEXT"] == nil)
    }

    @Test func aProgramCanTurnOffWhatTheBottleTurnedOn() {
        #expect(LaunchSettings.resolve([LaunchSettings(dlss: true), LaunchSettings(dlss: false)]).dlss == false)
        #expect(LaunchSettings.resolve([LaunchSettings(dlss: true), LaunchSettings()]).dlss == true)
    }
}

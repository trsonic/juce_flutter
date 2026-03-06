# Architecture

## Rendering

Flutter cannot be embedded as a regular subview/child control — it needs to own a window's rendering surface. On both platforms, we solve this by creating a child window that the Flutter engine controls, positioned to overlap the JUCE component.

### macOS

Flutter's Metal/Impeller pipeline requires being the `contentViewController` of an `NSWindow`. We create a borderless, non-activating `NSPanel` and attach it as a child of the host window via `addChildWindow:ordered:`.

```
Host Window (JUCE standalone / DAW editor)
  └─ NSPanel (borderless, non-activating)
       └─ FlutterViewController
            └─ Metal/Impeller
```

**Why NSPanel?** Adding Flutter's view as a subview of the JUCE `NSView` results in transparent/empty content — Flutter's Metal compositor expects to own the window's backing store. The low-level C Embedder API (`FlutterEngineRun`) would allow custom compositors, but it's not exported from the standard `FlutterMacOS.framework`.

### Windows

A child `HWND` hosts the `FlutterDesktopViewController`, rendered via ANGLE/D3D. HWND parenting uses standard `SetParent()` + `WS_CHILD`.

```
Host Window (JUCE standalone / DAW editor)
  └─ Child HWND (WS_CHILD)
       └─ FlutterDesktopViewController
            └─ ANGLE/D3D
```

Windows routes mouse/keyboard input to child HWNDs automatically.

The VST3 DLL uses delay-load for `flutter_windows.dll`, so DAW hosts can load the plugin DLL without `flutter_windows.dll` on the DLL search path. The module calls `AddDllDirectory()` to resolve it from the plugin bundle at runtime.

## Deferred Initialization

Engine and view controller creation blocks the host's main run loop. If called during JUCE component construction, the host window never appears and timers never fire.

The solution is deferred init:

1. `initialize()` — creates the engine but does NOT start it
2. `startTimerHz(60)` — begins polling for the native peer
3. First `timerCallback` with a valid peer — starts the engine, creates the view controller, attaches the child window
4. Subsequent callbacks — update child window position to track the JUCE component

This pattern is the same on both platforms.

## Bundle Resolution

In a DAW, the "main bundle" points to the host application, not the plugin. Both platforms use address-based lookup to find the plugin binary and walk up to the bundle root.

### macOS

Uses `dladdr()` on a known function address:

```objc
Dl_info info;
dladdr((void*)&FlutterBundleResolver::resolveFromPlugin, &info);
// info.dli_fname = ".../Plugin.vst3/Contents/MacOS/Plugin"
// Walk up to bundle root
```

### Windows

Uses `GetModuleHandleEx` with `GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS`:

```cpp
HMODULE hModule;
GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
    (LPCWSTR)&FlutterBundleResolver::resolveFromPlugin, &hModule);
// GetModuleFileNameW → walk up to bundle root
```

### Bundle layouts

**macOS (VST3/Standalone):**

```
Plugin.vst3/Contents/
├── MacOS/Plugin
├── Frameworks/
│   ├── FlutterMacOS.framework
│   └── App.framework
└── Resources/
    └── flutter_assets/
```

**Windows (VST3):**

```
Plugin.vst3/Contents/
├── x86_64-win/
│   ├── Plugin.vst3              (the DLL)
│   └── flutter_windows.dll
└── Resources/
    ├── flutter_assets/
    ├── app.so                   (AOT snapshot)
    ├── flutter_windows.dll
    └── icudtl.dat
```

**Windows (Standalone):**

```
Standalone/
├── Flutter Plugin Example.exe
├── flutter_windows.dll
├── icudtl.dat
├── app.so
└── flutter_assets/
```

## Bridge

The C++ to Dart bridge uses Flutter's `MethodChannel` API. The bridge abstraction (`FlutterBridge.h`) is cross-platform, with platform-specific implementations for the channel layer.

| | macOS | Windows |
|---|---|---|
| Channel API | `FlutterMethodChannel` (ObjC) | `flutter::MethodChannel<>` (C++) |
| Codec | `FlutterStandardMethodCodec` | `flutter::StandardMethodCodec` |
| Value types | `NSNumber`, `NSDictionary`, `NSArray` | `flutter::EncodableValue` (std::variant) |

## Host Compatibility

| Host | macOS | Windows |
|------|-------|---------|
| Standalone | Works | Works |
| REAPER | Works | Works |
| Logic Pro | Untested | N/A |
| Ableton | Untested | Untested |
| Other DAWs | Untested | Untested |

On macOS, SWELL (the Win32 emulation layer used by REAPER) supports `addChildWindow:ordered:` on its modeless windows. The `@try/@catch` fallback ensures graceful degradation if a host doesn't support it.

On Windows, child HWND parenting via `SetParent()` is standard Win32 and should work across hosts.

## Audio Analysis Pipeline

The example plugin demonstrates real-time audio visualization:

```
Audio Thread (processBlock)         UI Thread (30Hz timer)         Flutter (Dart)
┌──────────────────────┐    atomic    ┌──────────────────┐   MethodChannel   ┌──────────────┐
│ RMS, Peak, Crest     │───────────→│ Read analysis    │────────────────→│ Waveform     │
│ FFT → 32 bands       │   floats   │ Pack into JSON   │   invoke()      │ Spectrum     │
│ Waveform downsample  │            │ bridge.invoke()  │                 │ Level meters │
└──────────────────────┘            └──────────────────┘                 └──────────────┘
```

- **Lock-free**: All shared data uses `std::atomic<float>` with relaxed ordering
- **FFT**: 4096-point Hann-windowed FFT, binned into log-spaced bands (20Hz-20kHz)
- **Smoothing**: Attack/release envelope on RMS and peak values

## Code Signing (macOS)

Embedded frameworks must be re-signed after copying into the plugin bundle:

```bash
codesign --deep --force --sign - Plugin.vst3
```

Without this, macOS kills the host process with `SIGKILL (Code Signature Invalid)`. The build script handles this automatically.

/*******************************************************************************
 * FlutterRenderer_win — Windows renderer via child HWND.
 *
 * Uses the Flutter Windows embedding API (flutter_windows.h) to create a
 * FlutterDesktopEngine + FlutterDesktopViewController. The VC gives us an
 * HWND which we parent inside the JUCE plugin's HWND.
 *
 * Key differences from macOS:
 *   - No Metal/Impeller compositing issues — HWND child windows just work
 *   - No SWELL concerns (SWELL is macOS-only for REAPER)
 *   - Uses flutter_windows.dll (not a .framework)
 *   - AOT snapshot is app.so (not App.framework)
 *
 * Required files in plugin bundle:
 *   <VST3>/Contents/Resources/
 *     ├── flutter_assets/
 *     ├── app.so                  (AOT snapshot)
 *     ├── flutter_windows.dll
 *     └── icudtl.dat
 *
 * Build requirements:
 *   - Flutter SDK with Windows desktop support
 *   - flutter_windows.h from Flutter SDK engine artifacts
 *   - Link against flutter_windows.dll
 ******************************************************************************/

#include "FlutterRenderer.h"
#include "FlutterComponent.h"

#if JUCE_WINDOWS

// Flutter Windows embedding API.
// Path: <flutter_sdk>/bin/cache/artifacts/engine/windows-x64-release/
// Headers: flutter_windows.h, flutter_export.h, flutter_messenger.h, etc.
#include <flutter_windows.h>

#include <Windows.h>

namespace juce_flutter {

//==============================================================================
class FlutterRendererWin : public FlutterRenderer {
 public:
  explicit FlutterRendererWin(RenderMode mode) : mode_(mode) {}
  ~FlutterRendererWin() override { shutdown(); }

  //============================================================================
  // Lifecycle

  bool initialize(const juce::String& appFrameworkPath,
                  const juce::String& assetsPath,
                  const juce::String& /*flutterFrameworkPath*/) override {
    // On Windows:
    //   appFrameworkPath = path to directory containing app.so
    //   assetsPath = path to flutter_assets directory
    //
    // The Flutter engine needs:
    //   - icu_data_path: path to icudtl.dat
    //   - assets_path: path to flutter_assets/
    //   - aot_library_path: path to app.so (release mode)

    assetsPath_ = assetsPath;
    aotLibraryPath_ = appFrameworkPath;

    // Derive ICU data path (sibling of flutter_assets).
    juce::File assetsDir(assetsPath);
    icuDataPath_ = assetsDir.getParentDirectory()
                       .getChildFile("icudtl.dat")
                       .getFullPathName();

    if (!juce::File(icuDataPath_).existsAsFile()) {
      DBG("juce_flutter: icudtl.dat not found at: " + icuDataPath_);
      return false;
    }

    // Pre-load flutter_windows.dll from the bundle directory before any
    // delay-loaded Flutter API calls. We use LoadLibraryEx with
    // LOAD_WITH_ALTERED_SEARCH_PATH so the DLL's own dependencies resolve
    // relative to its location — without modifying the process-wide DLL
    // search order (which would break the host DAW and other plugins).
    juce::File flutterDll = assetsDir.getParentDirectory()
                                .getChildFile("flutter_windows.dll");
    if (flutterDll.existsAsFile()) {
      flutterDllHandle_ = LoadLibraryExW(
          flutterDll.getFullPathName().toWideCharPointer(),
          nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
      if (!flutterDllHandle_)
        DBG("juce_flutter: Failed to load flutter_windows.dll from: "
            + flutterDll.getFullPathName());
    }

    // Create engine properties.
    FlutterDesktopEngineProperties props = {};
    props.assets_path = assetsPath_.toWideCharPointer();
    props.icu_data_path = icuDataPath_.toWideCharPointer();
    props.aot_library_path = aotLibraryPath_.toWideCharPointer();

    // No dart entrypoint args for now.
    props.dart_entrypoint_argc = 0;
    props.dart_entrypoint_argv = nullptr;

    engine_ = FlutterDesktopEngineCreate(&props);
    if (!engine_) {
      DBG("juce_flutter: Failed to create Flutter engine");
      return false;
    }

    if (!FlutterDesktopEngineRun(engine_, nullptr)) {
      DBG("juce_flutter: Failed to run Flutter engine");
      FlutterDesktopEngineDestroy(engine_);
      engine_ = nullptr;
      return false;
    }

    running_ = true;
    return true;
  }

  void shutdown() override {
    if (viewController_) {
      // ViewControllerDestroy takes ownership of the engine — don't double-free.
      FlutterDesktopViewControllerDestroy(viewController_);
      viewController_ = nullptr;
      engine_ = nullptr;
    } else if (engine_) {
      FlutterDesktopEngineDestroy(engine_);
      engine_ = nullptr;
    }
    trackedComponent_ = nullptr;
    flutterHwnd_ = nullptr;
    running_ = false;

    if (flutterDllHandle_) {
      FreeLibrary(flutterDllHandle_);
      flutterDllHandle_ = nullptr;
    }
  }

  bool isRunning() const override { return running_; }

  //============================================================================
  // Rendering

  void setSize(int width, int height) override {
    if (width <= 0 || height <= 0) return;
    width_ = width;
    height_ = height;

    // Resize the Flutter HWND if it exists.
    if (flutterHwnd_) {
      SetWindowPos(flutterHwnd_, nullptr, 0, 0, width, height,
                   SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }

  void paint(juce::Graphics& g, juce::Rectangle<int> bounds) override {
    // Flutter renders directly via its HWND — nothing to paint when attached.
    if (flutterHwnd_) return;

    g.fillAll(juce::Colour(0xFF0A0A18));
    if (running_) {
      g.setColour(juce::Colour(0xFF606080));
      g.setFont(14.0f);
      g.drawText(engine_ ? "Attaching Flutter view..."
                         : "Starting Flutter engine...",
                 bounds, juce::Justification::centred);
    }
  }

  bool needsRepaint() const override {
    return running_ && !flutterHwnd_;
  }

  //============================================================================
  // Child HWND management

  void attachToComponent(juce::Component* component) override {
    if (flutterHwnd_ || !engine_ || !component) return;

    auto* peer = component->getPeer();
    if (!peer) return;

    HWND hostHwnd = (HWND)peer->getNativeHandle();
    if (!hostHwnd) return;

    // Create a FlutterDesktopViewController — this gives us an HWND.
    viewController_ = FlutterDesktopViewControllerCreate(
        width_, height_, engine_);

    if (!viewController_) {
      DBG("juce_flutter: Failed to create view controller");
      return;
    }

    // Get the Flutter view's HWND.
    FlutterDesktopViewRef view =
        FlutterDesktopViewControllerGetView(viewController_);
    flutterHwnd_ = FlutterDesktopViewGetHWND(view);

    if (!flutterHwnd_) {
      DBG("juce_flutter: Failed to get Flutter HWND");
      FlutterDesktopViewControllerDestroy(viewController_);
      viewController_ = nullptr;
      return;
    }

    // Parent the Flutter HWND inside the JUCE host HWND.
    SetParent(flutterHwnd_, hostHwnd);

    // Set child window style (remove WS_POPUP, add WS_CHILD).
    auto style = GetWindowLongPtr(flutterHwnd_, GWL_STYLE);
    style = (style & ~WS_POPUP) | WS_CHILD | WS_VISIBLE;
    SetWindowLongPtr(flutterHwnd_, GWL_STYLE, style);

    // Position at origin, fill the component bounds.
    auto bounds = component->getLocalBounds();
    SetWindowPos(flutterHwnd_, nullptr,
                 0, 0, bounds.getWidth(), bounds.getHeight(),
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);

    trackedComponent_ = component;
  }

  void updatePosition() override {
    if (!flutterHwnd_ || !trackedComponent_) return;

    auto bounds = trackedComponent_->getLocalBounds();
    int w = bounds.getWidth();
    int h = bounds.getHeight();

    if (w <= 0 || h <= 0) return;

    // Resize Flutter HWND to match component.
    RECT currentRect;
    GetClientRect(flutterHwnd_, &currentRect);
    if (currentRect.right != w || currentRect.bottom != h) {
      SetWindowPos(flutterHwnd_, nullptr, 0, 0, w, h,
                   SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }

  //============================================================================
  // Input forwarding
  //
  // Since Flutter's HWND is a child of the host HWND, Windows routes mouse
  // and keyboard events directly to it. No manual forwarding needed for
  // basic interaction. These methods are kept as hooks for future use.

  void sendMouseEvent(juce::Point<float> /*position*/, bool /*isDown*/,
                      bool /*isUp*/) override {
    // Not needed — Windows routes events to child HWND automatically.
  }

  void sendScrollEvent(juce::Point<float> /*position*/, float /*deltaX*/,
                       float /*deltaY*/) override {
    // Not needed — Windows routes WM_MOUSEWHEEL to child HWND.
  }

  bool sendKeyEvent(const juce::KeyPress& /*key*/) override {
    // Not needed — Windows routes keyboard input to focused child.
    return false;
  }

  //============================================================================
  // Bridge access

  void* getNativeEngine() const override {
    // Return the FlutterDesktopEngine handle.
    // The bridge will need to get the messenger from this:
    //   FlutterDesktopEngineGetMessenger(engine)
    return running_ ? (void*)engine_ : nullptr;
  }

 private:
  RenderMode mode_;
  FlutterDesktopEngineRef engine_ = nullptr;
  FlutterDesktopViewControllerRef viewController_ = nullptr;
  HWND flutterHwnd_ = nullptr;
  HMODULE flutterDllHandle_ = nullptr;
  juce::Component* trackedComponent_ = nullptr;
  bool running_ = false;
  int width_ = 800;
  int height_ = 600;

  juce::String assetsPath_;
  juce::String aotLibraryPath_;
  juce::String icuDataPath_;
};

//==============================================================================
std::unique_ptr<FlutterRenderer> FlutterRenderer::create(RenderMode mode) {
  return std::make_unique<FlutterRendererWin>(mode);
}

}  // namespace juce_flutter

#endif  // JUCE_WINDOWS

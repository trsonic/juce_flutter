/*******************************************************************************
 * FlutterRenderer — Abstract interface for platform-specific Flutter rendering.
 *
 * Each platform provides a concrete implementation:
 *   - FlutterRenderer_mac.mm (macOS: child NSPanel + Metal/Impeller)
 *   - FlutterRenderer_win.cpp (Windows: future)
 ******************************************************************************/

#pragma once

#include <juce_gui_basics/juce_gui_basics.h>
#include <memory>

namespace juce_flutter {

enum class RenderMode;

//==============================================================================
/// Resolved bundle paths for Flutter assets.
struct FlutterBundlePaths {
  juce::String appFrameworkPath;
  juce::String assetsPath;
  juce::String flutterFrameworkPath;
  bool valid = false;
};

//==============================================================================
/// Resolves Flutter bundle paths from the plugin binary location.
struct FlutterBundleResolver {
  /// Find App.framework, flutter_assets, and FlutterMacOS.framework
  /// relative to the current binary (works for .app, .vst3, .component).
  static FlutterBundlePaths resolveFromPlugin();
};

//==============================================================================
/// Abstract renderer interface.
///
/// Manages FlutterEngine lifecycle, offscreen rendering, and input dispatch.
class FlutterRenderer {
 public:
  virtual ~FlutterRenderer() = default;

  /// Factory: create the appropriate renderer for the current platform/mode.
  static std::unique_ptr<FlutterRenderer> create(RenderMode mode);

  //============================================================================
  // Lifecycle

  /// Initialize the Flutter engine with the given bundle paths.
  virtual bool initialize(const juce::String& appFrameworkPath,
                          const juce::String& assetsPath,
                          const juce::String& flutterFrameworkPath) = 0;

  /// Shut down the engine and release resources.
  virtual void shutdown() = 0;

  /// Whether the engine is running.
  virtual bool isRunning() const = 0;

  //============================================================================
  // Rendering

  /// Set the render target size (called on resize).
  virtual void setSize(int width, int height) = 0;

  /// Paint the current Flutter frame into the given graphics context.
  virtual void paint(juce::Graphics& g, juce::Rectangle<int> bounds) = 0;

  /// Whether the rendered content has changed since last paint.
  virtual bool needsRepaint() const = 0;

  //============================================================================
  // Input forwarding

  /// Send a mouse event to Flutter.
  /// @param position Local position within the component.
  /// @param isDown Whether the primary button is pressed.
  /// @param isUp Whether the primary button was just released.
  virtual void sendMouseEvent(juce::Point<float> position, bool isDown,
                              bool isUp) = 0;

  /// Send a scroll event to Flutter.
  virtual void sendScrollEvent(juce::Point<float> position, float deltaX,
                               float deltaY) = 0;

  /// Send a key event to Flutter.
  /// @return true if the event was consumed.
  virtual bool sendKeyEvent(const juce::KeyPress& key) = 0;

  //============================================================================
  // Child panel management (macOS)

  /// Attach the Flutter child panel to a JUCE component's host window.
  virtual void attachToComponent(juce::Component* component) = 0;

  /// Update child panel position to track the JUCE component.
  virtual void updatePosition() = 0;

  //============================================================================
  // Bridge access

  /// Get the native engine handle for bridge setup.
  /// On macOS this is FlutterEngine*; cast appropriately.
  virtual void* getNativeEngine() const = 0;
};

}  // namespace juce_flutter

/*******************************************************************************
 * FlutterComponent — A juce::Component that hosts a Flutter UI.
 *
 * Usage:
 *   FlutterComponent flutter;
 *   flutter.loadFromBundle(bundlePath);
 *   addAndMakeVisible(flutter);
 ******************************************************************************/

#pragma once

#include <juce_gui_basics/juce_gui_basics.h>
#include <memory>
#include <functional>

namespace juce_flutter {

class FlutterRenderer;
class FlutterBridge;

//==============================================================================
/// Rendering mode for the Flutter content.
enum class RenderMode {
    /// Automatic: use direct compositing in standalone, offscreen in plugins.
    automatic,

    /// Direct: child NSPanel with Metal compositing. Only works in standalone.
    direct,

    /// Offscreen: hidden window + pixel readback. Works everywhere.
    offscreen
};

//==============================================================================
/// A JUCE component that displays a Flutter UI.
///
/// The component manages a FlutterEngine, renders the Dart UI, and forwards
/// mouse/keyboard input. Communication with the Dart side is via FlutterBridge.
class FlutterComponent : public juce::Component, private juce::Timer {
 public:
  FlutterComponent();
  ~FlutterComponent() override;

  //============================================================================
  // Lifecycle

  /// Load Flutter from an App.framework bundle and flutter_assets directory.
  /// @param appFrameworkPath Path to App.framework (contains AOT snapshot).
  /// @param assetsPath Path to flutter_assets directory. If empty, looks
  ///                   inside App.framework/Resources/flutter_assets.
  /// @param flutterFrameworkPath Path to FlutterMacOS.framework. If empty,
  ///                             looks in the same Frameworks/ directory.
  /// @return true if the engine started successfully.
  bool loadFromBundle(const juce::String& appFrameworkPath,
                      const juce::String& assetsPath = {},
                      const juce::String& flutterFrameworkPath = {});

  /// Load Flutter from the plugin's own bundle (auto-resolved via dladdr).
  /// Looks for App.framework and FlutterMacOS.framework in Contents/Frameworks.
  /// @return true if the engine started successfully.
  bool loadFromPluginBundle();

  /// Shut down the Flutter engine and release all resources.
  void shutdown();

  /// Whether the Flutter engine is running.
  bool isEngineRunning() const;

  //============================================================================
  // Configuration

  /// Set the rendering mode. Must be called before loadFromBundle().
  void setRenderMode(RenderMode mode);

  /// Set the target frame rate for offscreen rendering (default 60).
  void setTargetFps(int fps);

  //============================================================================
  // Bridge

  /// Get the bridge for C++ ↔ Dart communication.
  FlutterBridge* getBridge() const;

  //============================================================================
  // juce::Component overrides

  void paint(juce::Graphics& g) override;
  void resized() override;
  void mouseDown(const juce::MouseEvent& e) override;
  void mouseUp(const juce::MouseEvent& e) override;
  void mouseDrag(const juce::MouseEvent& e) override;
  void mouseMove(const juce::MouseEvent& e) override;
  void mouseWheelMove(const juce::MouseEvent& e,
                      const juce::MouseWheelDetails& w) override;
  bool keyPressed(const juce::KeyPress& key) override;

 private:
  void timerCallback() override;

  struct Impl;
  std::unique_ptr<Impl> impl_;

  JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(FlutterComponent)
};

}  // namespace juce_flutter

/*******************************************************************************
 * FlutterBridge — C++ ↔ Dart communication via FlutterMethodChannel.
 ******************************************************************************/

#pragma once

#include <juce_core/juce_core.h>
#include <functional>
#include <memory>

namespace juce_flutter {

class FlutterRenderer;

//==============================================================================
/// Bidirectional bridge between C++ and Dart using FlutterMethodChannel.
///
/// Supports:
///   - Invoking Dart methods from C++ with JSON arguments
///   - Registering C++ handlers for calls from Dart
///   - Parameter sync (audio param ID + value)
class FlutterBridge {
 public:
  explicit FlutterBridge(FlutterRenderer* renderer);
  ~FlutterBridge();

  //============================================================================
  // C++ → Dart

  /// Invoke a method on the Dart side.
  /// @param method The method name.
  /// @param args JSON-compatible arguments (var map).
  void invoke(const juce::String& method,
              const juce::var& args = juce::var());

  /// Convenience: send a parameter update to Dart.
  void sendParameter(const juce::String& paramId, float value);

  /// Alias for sendParameter (matches common naming convention).
  void sendParameterUpdate(const juce::String& paramId, float value) {
    sendParameter(paramId, value);
  }

  //============================================================================
  // Dart → C++

  /// Callback type for method calls from Dart.
  /// Return a var result (or var() for void).
  using MethodHandler =
      std::function<juce::var(const juce::String& method, const juce::var& args)>;

  /// Register a handler for all incoming method calls on this channel.
  void setMethodHandler(MethodHandler handler);

  /// Callback type for parameter changes from Dart.
  using ParameterCallback =
      std::function<void(const juce::String& paramId, float value)>;

  /// Register a callback for parameter changes from Flutter.
  /// Internally sets a method handler that intercepts "setParameter" calls.
  void setParameterCallback(ParameterCallback cb);

  //============================================================================
  // Configuration

  /// Set the channel name (default: "com.jahlion.juce_flutter/bridge").
  void setChannelName(const juce::String& name);

  //============================================================================
  // Internal — used by platform renderer to wire the native channel.

  FlutterRenderer* getRenderer() const;
  juce::String getChannelName() const;
  void setNativeChannel(void* channel);
  void* getNativeChannel() const;
  void releaseNativeChannel();

  /// Install the Dart→C++ method handler on the native channel.
  /// Must be called after the engine has started.
  void registerNativeHandler();

  /// Dispatch a method call from the native channel to the registered handler.
  juce::var dispatchMethod(const juce::String& method, const juce::var& args);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;

  JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(FlutterBridge)
};

}  // namespace juce_flutter

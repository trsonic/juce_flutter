/*******************************************************************************
 * FlutterBridge — Cross-platform logic.
 * Platform-specific method channel invocation is in FlutterBridge_mac.mm.
 ******************************************************************************/

#include "FlutterBridge.h"
#include "FlutterRenderer.h"

namespace juce_flutter {

//==============================================================================
struct FlutterBridge::Impl {
  FlutterRenderer* renderer = nullptr;
  MethodHandler handler;
  juce::String channelName{"com.jahlion.juce_flutter/bridge"};
  void* nativeChannel = nullptr;  // FlutterMethodChannel* on macOS.
};

//==============================================================================
FlutterBridge::FlutterBridge(FlutterRenderer* renderer)
    : impl_(std::make_unique<Impl>()) {
  impl_->renderer = renderer;
}

FlutterBridge::~FlutterBridge() {
  releaseNativeChannel();
}

//==============================================================================
void FlutterBridge::sendParameter(const juce::String& paramId, float value) {
  juce::DynamicObject::Ptr obj(new juce::DynamicObject());
  obj->setProperty("id", paramId);
  obj->setProperty("value", value);
  invoke("parameterChanged", juce::var(obj.get()));
}

void FlutterBridge::setMethodHandler(MethodHandler handler) {
  impl_->handler = std::move(handler);
}

void FlutterBridge::setParameterCallback(ParameterCallback cb) {
  setMethodHandler([callback = std::move(cb)](
                       const juce::String& method,
                       const juce::var& args) -> juce::var {
    if (method == "setParameter" && args.isObject()) {
      auto id = args.getProperty("id", "").toString();
      auto value = static_cast<float>(args.getProperty("value", 0.0));
      if (callback) callback(id, value);
    }
    return {};
  });
}

void FlutterBridge::setChannelName(const juce::String& name) {
  impl_->channelName = name;
}

juce::var FlutterBridge::dispatchMethod(const juce::String& method,
                                         const juce::var& args) {
  if (impl_->handler)
    return impl_->handler(method, args);
  return {};
}

// Fallback for platforms without native channel implementations.
#if !JUCE_MAC && !JUCE_WINDOWS
void FlutterBridge::releaseNativeChannel() {
  setNativeChannel(nullptr);
}

void FlutterBridge::invoke(const juce::String& method, const juce::var& args) {
  juce::ignoreUnused(method, args);
}

void FlutterBridge::registerNativeHandler() {}
#endif

FlutterRenderer* FlutterBridge::getRenderer() const {
  return impl_->renderer;
}

juce::String FlutterBridge::getChannelName() const {
  return impl_->channelName;
}

void FlutterBridge::setNativeChannel(void* channel) {
  impl_->nativeChannel = channel;
}

void* FlutterBridge::getNativeChannel() const {
  return impl_->nativeChannel;
}

}  // namespace juce_flutter

/*******************************************************************************
 * FlutterBridge_win — Windows FlutterMethodChannel implementation.
 *
 * Uses the Flutter Windows messenger API to send/receive method channel
 * messages. The Windows embedding API provides:
 *   - FlutterDesktopEngineGetMessenger() → binary messenger
 *   - FlutterDesktopMessengerSend() → send binary data
 *   - FlutterDesktopMessengerSetCallback() → receive binary data
 *
 * Unlike macOS where we use FlutterMethodChannel ObjC API, on Windows we
 * encode/decode messages manually using Flutter's StandardMethodCodec.
 *
 * TODO: This is a scaffold. Full implementation requires:
 *   1. Include flutter_windows.h for messenger API
 *   2. Implement StandardMethodCodec encoding/decoding
 *   3. Or use the C++ wrapper from flutter/flutter (method_channel.h)
 *
 * The flutter/flutter repo provides C++ wrapper classes:
 *   - flutter::MethodChannel<> (in flutter/method_channel.h)
 *   - flutter::StandardMethodCodec
 *   - flutter::EncodableValue
 * These are available in the Flutter Windows client wrapper library.
 ******************************************************************************/

#include "FlutterBridge.h"
#include "FlutterRenderer.h"

#if JUCE_WINDOWS

// Flutter Windows C++ wrapper headers.
// These come from the Flutter SDK's cpp_client_wrapper:
//   <flutter_sdk>/bin/cache/artifacts/engine/windows-x64/
//     cpp_client_wrapper/include/flutter/
//
// You'll need to add this to your include path in CMake.
#include <flutter_windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter/encodable_value.h>

// Internal wrapper header for BinaryMessengerImpl (wraps FlutterDesktopMessengerRef).
#include "binary_messenger_impl.h"

#include <memory>
#include <variant>

namespace juce_flutter {

//==============================================================================
// Convert juce::var → flutter::EncodableValue.

static flutter::EncodableValue varToEncodable(const juce::var& v) {
  if (v.isVoid() || v.isUndefined()) return flutter::EncodableValue();
  if (v.isBool()) return flutter::EncodableValue((bool)v);
  if (v.isInt()) return flutter::EncodableValue((int)v);
  if (v.isInt64()) return flutter::EncodableValue((int64_t)(juce::int64)v);
  if (v.isDouble()) return flutter::EncodableValue((double)v);
  if (v.isString()) return flutter::EncodableValue(v.toString().toStdString());

  if (v.isArray()) {
    flutter::EncodableList list;
    for (int i = 0; i < v.size(); ++i)
      list.push_back(varToEncodable(v[i]));
    return flutter::EncodableValue(list);
  }

  if (v.isObject()) {
    if (auto* obj = v.getDynamicObject()) {
      flutter::EncodableMap map;
      for (auto& prop : obj->getProperties()) {
        map[flutter::EncodableValue(prop.name.toString().toStdString())] =
            varToEncodable(prop.value);
      }
      return flutter::EncodableValue(map);
    }
  }

  return flutter::EncodableValue();
}

//==============================================================================
// Convert flutter::EncodableValue → juce::var.

static juce::var encodableToVar(const flutter::EncodableValue& ev) {
  if (std::holds_alternative<std::monostate>(ev)) return {};
  if (std::holds_alternative<bool>(ev)) return std::get<bool>(ev);
  if (std::holds_alternative<int32_t>(ev)) return std::get<int32_t>(ev);
  if (std::holds_alternative<int64_t>(ev)) return (juce::int64)std::get<int64_t>(ev);
  if (std::holds_alternative<double>(ev)) return std::get<double>(ev);
  if (std::holds_alternative<std::string>(ev))
    return juce::String(std::get<std::string>(ev));

  if (std::holds_alternative<flutter::EncodableList>(ev)) {
    juce::var arr;
    for (auto& item : std::get<flutter::EncodableList>(ev))
      arr.append(encodableToVar(item));
    return arr;
  }

  if (std::holds_alternative<flutter::EncodableMap>(ev)) {
    auto* dyn = new juce::DynamicObject();
    for (auto& [k, v] : std::get<flutter::EncodableMap>(ev)) {
      if (std::holds_alternative<std::string>(k))
        dyn->setProperty(juce::String(std::get<std::string>(k)),
                          encodableToVar(v));
    }
    return juce::var(dyn);
  }

  return {};
}

//==============================================================================
// Bundle the BinaryMessengerImpl and MethodChannel together so both are
// owned via the single nativeChannel void* slot.

struct WinChannelBundle {
  std::unique_ptr<flutter::BinaryMessengerImpl> messenger;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
};

static WinChannelBundle* getBundle(FlutterBridge* bridge) {
  return static_cast<WinChannelBundle*>(bridge->getNativeChannel());
}

static flutter::MethodChannel<flutter::EncodableValue>* getChannel(
    FlutterBridge* bridge) {
  auto* bundle = getBundle(bridge);
  return bundle ? bundle->channel.get() : nullptr;
}

//==============================================================================
void FlutterBridge::releaseNativeChannel() {
  delete getBundle(this);
  setNativeChannel(nullptr);
}

//==============================================================================
void FlutterBridge::registerNativeHandler() {
  auto* renderer = getRenderer();
  if (!renderer) return;

  auto* engine = static_cast<FlutterDesktopEngineRef>(renderer->getNativeEngine());
  if (!engine) return;

  // Get the binary messenger from the engine.
  FlutterDesktopMessengerRef messengerRef =
      FlutterDesktopEngineGetMessenger(engine);
  if (!messengerRef) return;

  // Bundle messenger + channel together so both are owned by nativeChannel.
  auto bundle = std::make_unique<WinChannelBundle>();
  bundle->messenger = std::make_unique<flutter::BinaryMessengerImpl>(messengerRef);
  bundle->channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      bundle->messenger.get(), getChannelName().toStdString(),
      &flutter::StandardMethodCodec::GetInstance());

  auto* channel = bundle->channel.get();
  setNativeChannel(bundle.release());

  FlutterBridge* bridge = this;

  channel->SetMethodCallHandler(
      [bridge](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) {
        juce::String method(call.method_name());
        juce::var args;
        if (call.arguments())
          args = encodableToVar(*call.arguments());

        juce::var ret = bridge->dispatchMethod(method, args);

        if (ret.isVoid())
          result->Success();
        else
          result->Success(varToEncodable(ret));
      });
}

//==============================================================================
void FlutterBridge::invoke(const juce::String& method, const juce::var& args) {
  // Use the persistent channel if available.
  auto* ch = getChannel(this);
  if (!ch) return;

  flutter::EncodableValue encodedArgs =
      args.isVoid() ? flutter::EncodableValue() : varToEncodable(args);

  ch->InvokeMethod(method.toStdString(),
                   std::make_unique<flutter::EncodableValue>(encodedArgs));
}

}  // namespace juce_flutter

#endif  // JUCE_WINDOWS

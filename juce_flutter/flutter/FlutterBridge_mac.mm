/*******************************************************************************
 * FlutterBridge_mac — macOS FlutterMethodChannel implementation.
 *
 * Implements invoke() using FlutterMethodChannel to send data from C++ to Dart.
 * Sets up the method channel on the FlutterEngine's binary messenger.
 ******************************************************************************/

#include "FlutterBridge.h"
#include "FlutterRenderer.h"

#import <Cocoa/Cocoa.h>

#if __has_include(<FlutterMacOS/FlutterMacOS.h>)
 #import <FlutterMacOS/FlutterMacOS.h>
#else
 #import "FlutterMacOS.h"
#endif

namespace juce_flutter {

//==============================================================================
// Convert juce::var to NSDictionary/NSArray/NSNumber/NSString for Flutter.

static id varToNS(const juce::var& v) {
  if (v.isVoid() || v.isUndefined()) return [NSNull null];
  if (v.isBool()) return @((bool)v);
  if (v.isInt()) return @((int)v);
  if (v.isInt64()) return @((long long)(juce::int64)v);
  if (v.isDouble()) return @((double)v);
  if (v.isString()) return [NSString stringWithUTF8String:v.toString().toRawUTF8()];

  if (v.isArray()) {
    NSMutableArray* arr = [NSMutableArray arrayWithCapacity:(NSUInteger)v.size()];
    for (int i = 0; i < v.size(); ++i)
      [arr addObject:varToNS(v[i])];
    return arr;
  }

  if (v.isObject()) {
    if (auto* obj = v.getDynamicObject()) {
      NSMutableDictionary* dict = [NSMutableDictionary dictionary];
      for (auto& prop : obj->getProperties()) {
        NSString* key = [NSString stringWithUTF8String:
            prop.name.toString().toRawUTF8()];
        dict[key] = varToNS(prop.value);
      }
      return dict;
    }
  }

  return [NSNull null];
}

//==============================================================================
// Convert NSDictionary/NSArray/etc back to juce::var.

static juce::var nsToVar(id obj) {
  if (!obj || [obj isKindOfClass:[NSNull class]]) return {};
  if ([obj isKindOfClass:[NSNumber class]]) {
    NSNumber* num = obj;
    if (CFBooleanGetTypeID() == CFGetTypeID((__bridge CFTypeRef)num))
      return (bool)num.boolValue;
    const char* t = num.objCType;
    if (t && (t[0] == 'f' || t[0] == 'd'))
      return num.doubleValue;
    return (int)num.intValue;
  }
  if ([obj isKindOfClass:[NSString class]])
    return juce::String([obj UTF8String]);
  if ([obj isKindOfClass:[NSArray class]]) {
    juce::var arr;
    for (id item in obj) arr.append(nsToVar(item));
    return arr;
  }
  if ([obj isKindOfClass:[NSDictionary class]]) {
    auto* dyn = new juce::DynamicObject();
    for (NSString* key in obj)
      dyn->setProperty(juce::String([key UTF8String]), nsToVar(obj[key]));
    return juce::var(dyn);
  }
  return {};
}

//==============================================================================
void FlutterBridge::releaseNativeChannel() {
  // No-op: we no longer cache the channel (created fresh each invoke).
  setNativeChannel(nullptr);
}

//==============================================================================
void FlutterBridge::registerNativeHandler() {
  @autoreleasepool {
    auto* renderer = getRenderer();
    if (!renderer) return;

    void* rawEngine = renderer->getNativeEngine();
    if (!rawEngine) return;

    FlutterEngine* engine = (__bridge FlutterEngine*)rawEngine;

    NSString* channelName = [NSString stringWithUTF8String:
        getChannelName().toRawUTF8()];

    FlutterMethodChannel* channel = [FlutterMethodChannel
        methodChannelWithName:channelName
             binaryMessenger:engine.binaryMessenger];

    FlutterBridge* bridge = this;

    [channel setMethodCallHandler:^(FlutterMethodCall* call, FlutterResult result) {
      @autoreleasepool {
        juce::String method([call.method UTF8String]);
        juce::var args = nsToVar(call.arguments);

        juce::var ret = bridge->dispatchMethod(method, args);

        if (ret.isVoid())
          result(nil);
        else
          result(varToNS(ret));
      }
    }];
  }
}

//==============================================================================
void FlutterBridge::invoke(const juce::String& method, const juce::var& args) {
  @autoreleasepool {
    auto* renderer = getRenderer();
    if (!renderer) return;

    void* rawEngine = renderer->getNativeEngine();
    if (!rawEngine) return;

    FlutterEngine* engine = (__bridge FlutterEngine*)rawEngine;

    NSString* channelName = [NSString stringWithUTF8String:
        getChannelName().toRawUTF8()];
    NSString* methodName = [NSString stringWithUTF8String:
        method.toRawUTF8()];
    id arguments = args.isVoid() ? nil : varToNS(args);

    // Create a fresh channel each invocation — avoids retain/release issues.
    FlutterMethodChannel* channel = [FlutterMethodChannel
        methodChannelWithName:channelName
             binaryMessenger:engine.binaryMessenger];

    [channel invokeMethod:methodName arguments:arguments];
  }
}

}  // namespace juce_flutter

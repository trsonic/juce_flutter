/*******************************************************************************
 * juce_flutter — Module implementation file.
 *
 * JUCE modules require a single .cpp/.mm that includes all implementation files.
 * On macOS this is .mm (ObjC++). The Windows-specific files have #if guards
 * so they're harmless when compiled on macOS.
 ******************************************************************************/

#include "juce_flutter.h"

// Platform-specific renderer implementations.
#if JUCE_MAC
 #include "flutter/FlutterBundleResolver.mm"
 #include "flutter/FlutterRenderer_mac.mm"
 #include "flutter/FlutterBridge_mac.mm"
#elif JUCE_WINDOWS
 #include "flutter/FlutterBundleResolver_win.cpp"
 #include "flutter/FlutterRenderer_win.cpp"
 #include "flutter/FlutterBridge_win.cpp"
#endif

#include "flutter/FlutterComponent.cpp"
#include "flutter/FlutterBridge.cpp"

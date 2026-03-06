/*******************************************************************************
 * juce_flutter — Module implementation file (Windows/.cpp entry point).
 *
 * On Windows, JUCE compiles this .cpp. On macOS, JUCE compiles .mm instead.
 * Only one of .mm or .cpp is compiled per platform (JUCE prefers .mm on macOS).
 ******************************************************************************/

#if !__APPLE__  // Only compile on non-Apple platforms (Windows/Linux).

#include "juce_flutter.h"

#if JUCE_WINDOWS
 #include "flutter/FlutterBundleResolver_win.cpp"
 #include "flutter/FlutterRenderer_win.cpp"
 #include "flutter/FlutterBridge_win.cpp"
#endif

#include "flutter/FlutterComponent.cpp"
#include "flutter/FlutterBridge.cpp"

#endif  // !__APPLE__

/*******************************************************************************
 * FlutterBundleResolver — Locate Flutter assets from the plugin binary.
 *
 * In a DAW, [NSBundle mainBundle] returns the HOST's bundle. We use dladdr()
 * to find our own binary and resolve paths relative to our bundle.
 ******************************************************************************/

#include "FlutterRenderer.h"

#import <Foundation/Foundation.h>
#include <dlfcn.h>

namespace juce_flutter {

FlutterBundlePaths FlutterBundleResolver::resolveFromPlugin() {
  FlutterBundlePaths paths;

  // Find our own binary via dladdr.
  Dl_info info;
  if (!dladdr((void*)&FlutterBundleResolver::resolveFromPlugin, &info) ||
      !info.dli_fname) {
    NSLog(@"juce_flutter: ❌ dladdr failed");
    return paths;
  }

  NSString* binaryPath = [NSString stringWithUTF8String:info.dli_fname];
  NSLog(@"juce_flutter: Binary path: %@", binaryPath);

  // Binary is at <bundle>/Contents/MacOS/<name>. Walk up 3 levels.
  NSString* bundlePath = [[[binaryPath stringByDeletingLastPathComponent]
      stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];

  NSBundle* bundle = [NSBundle bundleWithPath:bundlePath];
  if (!bundle) return paths;

  // Look for App.framework in Contents/Frameworks/.
  NSString* fwDir = bundle.privateFrameworksPath;
  NSString* appFw =
      [fwDir stringByAppendingPathComponent:@"App.framework"];
  NSString* flutterFw =
      [fwDir stringByAppendingPathComponent:@"FlutterMacOS.framework"];

  NSLog(@"juce_flutter: Looking for App.framework at: %@", appFw);
  NSLog(@"juce_flutter: Looking for FlutterMacOS.framework at: %@", flutterFw);

  if (![[NSFileManager defaultManager] fileExistsAtPath:appFw]) {
    NSLog(@"juce_flutter: ❌ App.framework not found");
    return paths;
  }
  if (![[NSFileManager defaultManager] fileExistsAtPath:flutterFw]) {
    NSLog(@"juce_flutter: ❌ FlutterMacOS.framework not found");
    return paths;
  }

  // flutter_assets: first check App.framework/Resources/, then bundle
  // Resources/.
  NSString* assets =
      [[NSBundle bundleWithPath:appFw].resourcePath
          stringByAppendingPathComponent:@"flutter_assets"];
  if (![[NSFileManager defaultManager] fileExistsAtPath:assets]) {
    assets = [bundle.resourcePath
        stringByAppendingPathComponent:@"flutter_assets"];
  }

  paths.appFrameworkPath = juce::String([appFw UTF8String]);
  paths.flutterFrameworkPath = juce::String([flutterFw UTF8String]);
  paths.assetsPath = juce::String([assets UTF8String]);
  paths.valid = true;

  return paths;
}

}  // namespace juce_flutter

/*******************************************************************************
 * FlutterBundleResolver_win — Locate Flutter assets from plugin binary.
 *
 * Windows equivalent of FlutterBundleResolver.mm. Uses GetModuleFileName
 * to find the plugin DLL and resolves assets relative to it.
 *
 * Expected bundle layout for VST3:
 *   <name>.vst3/Contents/
 *     ├── x86_64-win/
 *     │   └── <name>.vst3         (the DLL)
 *     └── Resources/
 *         ├── flutter_assets/
 *         ├── app.so
 *         ├── flutter_windows.dll
 *         └── icudtl.dat
 *
 * For standalone (.exe):
 *   <dir>/
 *     ├── <name>.exe
 *     ├── flutter_assets/
 *     ├── app.so
 *     ├── flutter_windows.dll
 *     └── icudtl.dat
 ******************************************************************************/

#include "FlutterRenderer.h"

#if JUCE_WINDOWS

#include <Windows.h>

namespace juce_flutter {

// Helper: get the directory of the current module (DLL or EXE).
static juce::String getModuleDirectory() {
  HMODULE hModule = nullptr;

  // Get the module handle for the DLL containing this function.
  // This works for both VST3 (DLL) and standalone (EXE).
  GetModuleHandleExW(
      GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
          GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
      (LPCWSTR)&getModuleDirectory, &hModule);

  if (!hModule)
    hModule = GetModuleHandle(nullptr);  // Fallback to EXE.

  wchar_t path[MAX_PATH] = {};
  GetModuleFileNameW(hModule, path, MAX_PATH);

  return juce::File(juce::String(path)).getParentDirectory().getFullPathName();
}

FlutterBundlePaths FlutterBundleResolver::resolveFromPlugin() {
  FlutterBundlePaths paths;

  juce::String moduleDir = getModuleDirectory();
  juce::File moduleDirFile(moduleDir);

  // Strategy 1: VST3 bundle layout.
  // DLL is at <name>.vst3/Contents/x86_64-win/<name>.vst3
  // Resources are at <name>.vst3/Contents/Resources/
  {
    juce::File contentsDir = moduleDirFile.getParentDirectory();  // Contents/
    juce::File resourcesDir = contentsDir.getChildFile("Resources");

    if (resourcesDir.isDirectory()) {
      juce::File assets = resourcesDir.getChildFile("flutter_assets");
      juce::File appSo = resourcesDir.getChildFile("app.so");
      juce::File icuDat = resourcesDir.getChildFile("icudtl.dat");

      if (assets.isDirectory() && appSo.existsAsFile()) {
        paths.appFrameworkPath = appSo.getFullPathName();
        paths.assetsPath = assets.getFullPathName();
        paths.flutterFrameworkPath = resourcesDir.getFullPathName();
        paths.valid = true;

        DBG("juce_flutter: Resolved paths (VST3 bundle):");
        DBG("  app.so: " + paths.appFrameworkPath);
        DBG("  assets: " + paths.assetsPath);
        return paths;
      }
    }
  }

  // Strategy 2: Standalone layout (all files next to EXE).
  {
    juce::File assets = moduleDirFile.getChildFile("flutter_assets");
    juce::File appSo = moduleDirFile.getChildFile("app.so");

    if (assets.isDirectory() && appSo.existsAsFile()) {
      paths.appFrameworkPath = appSo.getFullPathName();
      paths.assetsPath = assets.getFullPathName();
      paths.flutterFrameworkPath = moduleDir;
      paths.valid = true;

      DBG("juce_flutter: Resolved paths (standalone):");
      DBG("  app.so: " + paths.appFrameworkPath);
      DBG("  assets: " + paths.assetsPath);
      return paths;
    }
  }

  // Strategy 3: Check parent directory (in case DLL is in a subdirectory).
  {
    juce::File parentDir = moduleDirFile.getParentDirectory();
    juce::File assets = parentDir.getChildFile("flutter_assets");
    juce::File appSo = parentDir.getChildFile("app.so");

    if (assets.isDirectory() && appSo.existsAsFile()) {
      paths.appFrameworkPath = appSo.getFullPathName();
      paths.assetsPath = assets.getFullPathName();
      paths.flutterFrameworkPath = parentDir.getFullPathName();
      paths.valid = true;

      DBG("juce_flutter: Resolved paths (parent dir):");
      DBG("  app.so: " + paths.appFrameworkPath);
      DBG("  assets: " + paths.assetsPath);
      return paths;
    }
  }

  DBG("juce_flutter: Failed to resolve Flutter bundle paths from: " + moduleDir);
  return paths;
}

}  // namespace juce_flutter

#endif  // JUCE_WINDOWS

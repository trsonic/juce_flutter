cmake_minimum_required(VERSION 3.22)
project(FlutterPluginExample VERSION 0.1.0)

set(CMAKE_CXX_STANDARD 17)

# ── JUCE via FetchContent ──────────────────────────────────────────────────────
include(FetchContent)
FetchContent_Declare(
    JUCE
    GIT_REPOSITORY https://github.com/juce-framework/JUCE.git
    GIT_TAG        8.0.12
    GIT_SHALLOW    TRUE
)
FetchContent_MakeAvailable(JUCE)

# ── Flutter framework paths (platform-specific) ───────────────────────────────

if(APPLE)
    # macOS: FlutterMacOS.framework
    if(NOT DEFINED FLUTTER_ENGINE_PATH)
        foreach(_prefix
            "/opt/homebrew/share/flutter"
            "$ENV{HOME}/flutter"
            "$ENV{HOME}/development/flutter")
            set(_candidate "${_prefix}/bin/cache/artifacts/engine/darwin-x64-release/FlutterMacOS.xcframework/macos-arm64_x86_64/FlutterMacOS.framework")
            if(EXISTS "${_candidate}")
                set(FLUTTER_ENGINE_PATH "${_candidate}")
                break()
            endif()
        endforeach()
    endif()

    if(NOT EXISTS "${FLUTTER_ENGINE_PATH}")
        message(FATAL_ERROR "FlutterMacOS.framework not found. Set FLUTTER_ENGINE_PATH.")
    endif()

    message(STATUS "Flutter framework: ${FLUTTER_ENGINE_PATH}")

elseif(WIN32)
    # Windows: flutter_windows.dll + headers
    if(NOT DEFINED FLUTTER_ENGINE_PATH)
        # Try common locations.
        foreach(_prefix
            "$ENV{FLUTTER_ROOT}"
            "$ENV{HOME}/flutter"
            "C:/flutter"
            "C:/src/flutter")
            set(_candidate "${_prefix}/bin/cache/artifacts/engine/windows-x64-release")
            if(EXISTS "${_candidate}/flutter_windows.dll")
                set(FLUTTER_ENGINE_PATH "${_candidate}")
                break()
            endif()
        endforeach()
    endif()

    if(NOT DEFINED FLUTTER_ENGINE_PATH OR NOT EXISTS "${FLUTTER_ENGINE_PATH}/flutter_windows.dll")
        message(FATAL_ERROR "Flutter Windows engine not found. Set FLUTTER_ENGINE_PATH to the directory containing flutter_windows.dll.")
    endif()

    message(STATUS "Flutter engine: ${FLUTTER_ENGINE_PATH}")
endif()

# ── juce_flutter module ───────────────────────────────────────────────────────
juce_add_module(${CMAKE_CURRENT_SOURCE_DIR}/../juce_flutter)

# ── Plugin target ─────────────────────────────────────────────────────────────
juce_add_plugin(FlutterPluginExample
    COMPANY_NAME         "JahLion Hub"
    PLUGIN_MANUFACTURER_CODE Jahl
    PLUGIN_CODE          Fltx
    FORMATS              Standalone VST3
    PRODUCT_NAME         "Flutter Plugin Example"
    NEEDS_MIDI_INPUT     FALSE
    NEEDS_MIDI_OUTPUT    FALSE
    IS_SYNTH             FALSE
    EDITOR_WANTS_KEYBOARD_FOCUS TRUE
)

target_sources(FlutterPluginExample
    PRIVATE
        src/PluginProcessor.cpp
        src/PluginEditor.cpp
)

target_compile_definitions(FlutterPluginExample
    PUBLIC
        JUCE_WEB_BROWSER=0
        JUCE_USE_CURL=0
        JUCE_VST3_CAN_REPLACE_VST2=0
        JUCE_DISPLAY_SPLASH_SCREEN=0
)

target_link_libraries(FlutterPluginExample
    PRIVATE
        juce_flutter
        juce::juce_audio_utils
        juce::juce_dsp
        juce::juce_gui_basics
    PUBLIC
        juce::juce_recommended_config_flags
        juce::juce_recommended_lto_flags
)

# ── Platform-specific Flutter linking ──────────────────────────────────────────

if(APPLE)
    set(FLUTTER_FW_DIR "${FLUTTER_ENGINE_PATH}/..")

    target_include_directories(FlutterPluginExample
        PUBLIC "${FLUTTER_ENGINE_PATH}/Headers"
    )
    target_compile_options(FlutterPluginExample
        PUBLIC "-F${FLUTTER_FW_DIR}"
    )
    target_link_libraries(FlutterPluginExample
        PRIVATE "-F${FLUTTER_FW_DIR}" "-framework FlutterMacOS"
    )
    set_target_properties(FlutterPluginExample PROPERTIES
        BUILD_RPATH "@executable_path/../Frameworks;@loader_path/../Frameworks"
        INSTALL_RPATH "@executable_path/../Frameworks;@loader_path/../Frameworks"
    )
    set_target_properties(FlutterPluginExample_Standalone PROPERTIES
        BUILD_RPATH "@executable_path/../Frameworks;@loader_path/../Frameworks"
        INSTALL_RPATH "@executable_path/../Frameworks;@loader_path/../Frameworks"
    )
    set_target_properties(FlutterPluginExample_VST3 PROPERTIES
        BUILD_RPATH "@loader_path/../Frameworks;@executable_path/../Frameworks"
        INSTALL_RPATH "@loader_path/../Frameworks;@executable_path/../Frameworks"
    )

elseif(WIN32)
    # Flutter Windows headers.
    target_include_directories(FlutterPluginExample
        PUBLIC "${FLUTTER_ENGINE_PATH}"
    )

    # Flutter C++ client wrapper (provides MethodChannel, EncodableValue, etc.)
    # The wrapper lives in the base engine dir (windows-x64), not the release dir.
    set(FLUTTER_CPP_WRAPPER "${FLUTTER_ENGINE_PATH}/cpp_client_wrapper")
    if(NOT EXISTS "${FLUTTER_CPP_WRAPPER}")
        # Fall back to sibling windows-x64 directory.
        get_filename_component(_engine_parent "${FLUTTER_ENGINE_PATH}" DIRECTORY)
        set(FLUTTER_CPP_WRAPPER "${_engine_parent}/windows-x64/cpp_client_wrapper")
    endif()
    if(EXISTS "${FLUTTER_CPP_WRAPPER}")
        target_include_directories(FlutterPluginExample
            PUBLIC "${FLUTTER_CPP_WRAPPER}/include"
                   "${FLUTTER_CPP_WRAPPER}"
        )

        # Build the wrapper as a static library.
        file(GLOB FLUTTER_WRAPPER_SOURCES "${FLUTTER_CPP_WRAPPER}/*.cc")
        add_library(flutter_wrapper STATIC ${FLUTTER_WRAPPER_SOURCES})
        target_include_directories(flutter_wrapper
            PUBLIC "${FLUTTER_CPP_WRAPPER}/include"
                   "${FLUTTER_CPP_WRAPPER}/include/flutter"
                   "${FLUTTER_CPP_WRAPPER}"
                   "${FLUTTER_ENGINE_PATH}"
        )
        target_link_libraries(FlutterPluginExample PRIVATE flutter_wrapper)
    endif()

    # Link flutter_windows.dll via delay-load so the VST3 DLL can be loaded
    # by hosts (e.g. REAPER) without flutter_windows.dll on the DLL search path.
    # The module calls AddDllDirectory() before the first Flutter API call.
    #
    # JUCE creates SharedCode (static lib) + _VST3/_Standalone (actual link targets).
    # Both the .dll.lib and /DELAYLOAD must go on the final link targets (not
    # SharedCode), otherwise the wrapper's obj files create regular imports that
    # bypass delay-load.
    foreach(_target FlutterPluginExample_VST3 FlutterPluginExample_Standalone)
        if(TARGET ${_target})
            target_link_libraries(${_target}
                PRIVATE "${FLUTTER_ENGINE_PATH}/flutter_windows.dll.lib"
                        "delayimp.lib"
            )
            target_link_options(${_target} PRIVATE "/DELAYLOAD:flutter_windows.dll")
        endif()
    endforeach()

    # Copy flutter_windows.dll to output directory for development.
    add_custom_command(TARGET FlutterPluginExample POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${FLUTTER_ENGINE_PATH}/flutter_windows.dll"
            "$<TARGET_FILE_DIR:FlutterPluginExample>"
    )

    # Copy flutter_windows.dll next to juce_vst3_helper.exe so it can load
    # the VST3 DLL during moduleinfo generation (LoadLibraryW needs deps).
    if(TARGET juce_vst3_helper)
        add_custom_command(TARGET juce_vst3_helper POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                "${FLUTTER_ENGINE_PATH}/flutter_windows.dll"
                "$<TARGET_FILE_DIR:juce_vst3_helper>"
        )
    endif()
endif()

cmake_minimum_required(VERSION 3.22)

# When included via FetchContent / add_subdirectory, register the JUCE module.
# Requires JUCE to already be available in the parent project.

if(COMMAND juce_add_module)
    juce_add_module(
        "${CMAKE_CURRENT_SOURCE_DIR}/juce_flutter"
        ALIAS_NAMESPACE juce_flutter
    )
else()
    message(WARNING "juce_flutter: JUCE not available — call juce_add_module manually")
endif()

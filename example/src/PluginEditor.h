#pragma once
#include "PluginProcessor.h"
#include <juce_flutter/juce_flutter.h>

class ExampleEditor : public juce::AudioProcessorEditor,
                       private juce::Timer {
 public:
  explicit ExampleEditor(ExampleProcessor& p);
  ~ExampleEditor() override;

  void resized() override;

 private:
  void timerCallback() override;
  void sendParameterStates();

  ExampleProcessor& processor_;
  juce_flutter::FlutterComponent flutter_;

  JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(ExampleEditor)
};

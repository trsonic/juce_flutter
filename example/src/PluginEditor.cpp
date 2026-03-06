#include "PluginEditor.h"

ExampleEditor::ExampleEditor(ExampleProcessor& p)
    : AudioProcessorEditor(p), processor_(p) {
  flutter_.loadFromPluginBundle();

  // Handle messages from Flutter (Dart → C++).
  if (auto* bridge = flutter_.getBridge()) {
    bridge->setMethodHandler([this](const juce::String& method,
                                     const juce::var& args) -> juce::var {
      if (method == "setParameter") {
        auto id = args.getProperty("id", "").toString();
        auto value = (float)args.getProperty("value", 0.0);
        if (auto* param = processor_.apvts.getParameter(id)) {
          auto range = param->getNormalisableRange();
          param->setValueNotifyingHost(range.convertTo0to1(value));
        }
      } else if (method == "resetParameter") {
        auto id = args.getProperty("id", "").toString();
        processor_.resetParameterToDefault(id);
      }
      return {};
    });
  }

  addAndMakeVisible(flutter_);

  setResizable(true, true);
  setResizeLimits(400, 300, 1920, 1080);
  setSize(1000, 700);

  startTimerHz(60);
}

ExampleEditor::~ExampleEditor() { stopTimer(); }

void ExampleEditor::resized() {
  flutter_.setBounds(getLocalBounds());
}

void ExampleEditor::timerCallback() {
  auto* bridge = flutter_.getBridge();
  if (!bridge) return;

  auto& a = processor_.analysis;

  // Levels.
  bridge->sendParameterUpdate("rmsLeft", a.rmsLeft.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("rmsRight", a.rmsRight.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("peakLeft", a.peakLeft.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("peakRight", a.peakRight.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("crest", a.crest.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("correlation", a.correlation.load(std::memory_order_relaxed));

  // Performance metrics.
  bridge->sendParameterUpdate("processBlockUs", a.processBlockUs.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("cpuLoad", a.cpuLoad.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("blockSize", (float)a.blockSize.load(std::memory_order_relaxed));
  bridge->sendParameterUpdate("sampleRate", a.sampleRate.load(std::memory_order_relaxed));

  // Spectrum (L + R).
  juce::var specL, specR;
  for (int i = 0; i < AudioAnalysis::kNumBands; ++i) {
    specL.append(a.spectrumL[i].load(std::memory_order_relaxed));
    specR.append(a.spectrumR[i].load(std::memory_order_relaxed));
  }

  juce::DynamicObject::Ptr specObj(new juce::DynamicObject());
  specObj->setProperty("left", specL);
  specObj->setProperty("right", specR);
  bridge->invoke("spectrum", juce::var(specObj.get()));

  // Waveform.
  juce::var waveformArray;
  for (int i = 0; i < AudioAnalysis::kWaveformSize; ++i)
    waveformArray.append(a.waveform[i].load(std::memory_order_relaxed));

  juce::DynamicObject::Ptr waveObj(new juce::DynamicObject());
  waveObj->setProperty("samples", waveformArray);
  bridge->invoke("waveform", juce::var(waveObj.get()));

  // XY scope.
  juce::var xyArray;
  for (int i = 0; i < AudioAnalysis::kXYScopeSize * 2; ++i)
    xyArray.append(a.xyScope[i].load(std::memory_order_relaxed));

  juce::DynamicObject::Ptr xyObj(new juce::DynamicObject());
  xyObj->setProperty("pairs", xyArray);
  bridge->invoke("xyScope", juce::var(xyObj.get()));

  // Parameter states → Flutter.
  sendParameterStates();
}

void ExampleEditor::sendParameterStates() {
  auto* bridge = flutter_.getBridge();
  if (!bridge) return;

  // Send all APVTS parameter values to Flutter.
  const juce::StringArray paramIds = {"gain", "pan", "mix", "lpFreq", "hpFreq", "filterType", "bypass"};
  for (const auto& id : paramIds) {
    if (auto* param = processor_.apvts.getParameter(id)) {
      float value = param->getNormalisableRange().convertFrom0to1(param->getValue());
      bridge->sendParameterUpdate(id, value);
    }
  }
}

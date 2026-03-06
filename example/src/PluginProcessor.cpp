#include "PluginProcessor.h"
#include "PluginEditor.h"
#include <cmath>

//==============================================================================
juce::AudioProcessorValueTreeState::ParameterLayout
ExampleProcessor::createParameterLayout() {
  std::vector<std::unique_ptr<juce::RangedAudioParameter>> params;

  params.push_back(std::make_unique<juce::AudioParameterFloat>(
      juce::ParameterID{"gain", 1}, "Gain",
      juce::NormalisableRange<float>(-60.0f, 12.0f, 0.1f), 0.0f,
      juce::AudioParameterFloatAttributes().withLabel("dB")));

  params.push_back(std::make_unique<juce::AudioParameterFloat>(
      juce::ParameterID{"pan", 1}, "Pan",
      juce::NormalisableRange<float>(-1.0f, 1.0f, 0.01f), 0.0f));

  params.push_back(std::make_unique<juce::AudioParameterFloat>(
      juce::ParameterID{"mix", 1}, "Mix",
      juce::NormalisableRange<float>(0.0f, 100.0f, 0.1f), 100.0f,
      juce::AudioParameterFloatAttributes().withLabel("%")));

  params.push_back(std::make_unique<juce::AudioParameterFloat>(
      juce::ParameterID{"lpFreq", 1}, "LP Frequency",
      juce::NormalisableRange<float>(20.0f, 20000.0f, 1.0f, 0.3f), 20000.0f,
      juce::AudioParameterFloatAttributes().withLabel("Hz")));

  params.push_back(std::make_unique<juce::AudioParameterFloat>(
      juce::ParameterID{"hpFreq", 1}, "HP Frequency",
      juce::NormalisableRange<float>(20.0f, 20000.0f, 1.0f, 0.3f), 20.0f,
      juce::AudioParameterFloatAttributes().withLabel("Hz")));

  params.push_back(std::make_unique<juce::AudioParameterChoice>(
      juce::ParameterID{"filterType", 1}, "Filter Type",
      juce::StringArray{"Off", "Low Pass", "High Pass", "Band Pass"}, 0));

  params.push_back(std::make_unique<juce::AudioParameterBool>(
      juce::ParameterID{"bypass", 1}, "Bypass", false));

  return {params.begin(), params.end()};
}

//==============================================================================
ExampleProcessor::ExampleProcessor()
    : AudioProcessor(BusesProperties()
                         .withInput("Input", juce::AudioChannelSet::stereo())
                         .withOutput("Output", juce::AudioChannelSet::stereo())),
      apvts(*this, nullptr, "Parameters", createParameterLayout()) {
  fftDataL_.fill(0.0f);
  fftDataR_.fill(0.0f);
}

void ExampleProcessor::prepareToPlay(double sampleRate, int samplesPerBlock) {
  sampleRate_ = sampleRate;
  fftIndex_ = 0;
  fftDataL_.fill(0.0f);
  fftDataR_.fill(0.0f);
  smoothedRmsL_ = smoothedRmsR_ = 0.0f;
  smoothedPeakL_ = smoothedPeakR_ = 0.0f;
  smoothedCorrelation_ = 0.0f;
  smoothedSpectrumL_.fill(0.0f);
  smoothedSpectrumR_.fill(0.0f);

  float blockRate = (float)sampleRate / (float)samplesPerBlock;
  auto timeToCoeff = [&](float timeSec) -> float {
    return 1.0f - std::exp(-1.0f / (timeSec * blockRate));
  };

  attackCoeff_ = timeToCoeff(kAttackTime);
  releaseCoeff_ = timeToCoeff(kReleaseTime);
  specAttackCoeff_ = timeToCoeff(kSpectrumAttack);
  specReleaseCoeff_ = timeToCoeff(kSpectrumRelease);

  // Prepare filters.
  juce::dsp::ProcessSpec spec{sampleRate, (juce::uint32)samplesPerBlock, 2};
  lpFilter_.prepare(spec);
  hpFilter_.prepare(spec);
  lpFilter_.reset();
  hpFilter_.reset();

  analysis.sampleRate.store((float)sampleRate, std::memory_order_relaxed);
  analysis.blockSize.store(samplesPerBlock, std::memory_order_relaxed);
}

void ExampleProcessor::releaseResources() {}

void ExampleProcessor::processBlock(juce::AudioBuffer<float>& buffer,
                                     juce::MidiBuffer&) {
  auto startTime = std::chrono::high_resolution_clock::now();

  const int numSamples = buffer.getNumSamples();
  const int numChannels = buffer.getNumChannels();
  if (numSamples == 0 || numChannels == 0) return;

  // Read parameters (atomic, lock-free).
  const float gainDb = apvts.getRawParameterValue("gain")->load();
  const float gainLin = juce::Decibels::decibelsToGain(gainDb);
  const float pan = apvts.getRawParameterValue("pan")->load();
  const float mix = apvts.getRawParameterValue("mix")->load() / 100.0f;
  const bool bypass = apvts.getRawParameterValue("bypass")->load() > 0.5f;

  // Apply gain + pan (constant-power pan law).
  if (!bypass) {
    float panL = std::cos(((float)juce::MathConstants<float>::halfPi) * (pan + 1.0f) * 0.5f);
    float panR = std::sin(((float)juce::MathConstants<float>::halfPi) * (pan + 1.0f) * 0.5f);

    for (int ch = 0; ch < numChannels; ++ch) {
      float* data = buffer.getWritePointer(ch);
      float panGain = ch == 0 ? panL : panR;
      float totalGain = gainLin * panGain;

      for (int i = 0; i < numSamples; ++i) {
        float dry = data[i];
        float wet = dry * totalGain;
        data[i] = dry * (1.0f - mix) + wet * mix;
      }
    }
  }

  // Apply filters.
  const int filterType = (int)apvts.getRawParameterValue("filterType")->load();
  const float lpFreq = apvts.getRawParameterValue("lpFreq")->load();
  const float hpFreq = apvts.getRawParameterValue("hpFreq")->load();

  if (!bypass && filterType > 0) {
    juce::dsp::AudioBlock<float> block(buffer);
    juce::dsp::ProcessContextReplacing<float> ctx(block);

    if (filterType == 1 || filterType == 3) {  // Low Pass or Band Pass.
      *lpFilter_.state = *juce::dsp::IIR::Coefficients<float>::makeLowPass(
          sampleRate_, lpFreq);
      lpFilter_.process(ctx);
    }
    if (filterType == 2 || filterType == 3) {  // High Pass or Band Pass.
      *hpFilter_.state = *juce::dsp::IIR::Coefficients<float>::makeHighPass(
          sampleRate_, hpFreq);
      hpFilter_.process(ctx);
    }
  }

  const float* left = buffer.getReadPointer(0);
  const float* right = numChannels > 1 ? buffer.getReadPointer(1) : left;

  // --- RMS, Peak, Correlation ---
  float sumL = 0.0f, sumR = 0.0f, sumLR = 0.0f;
  float peakL = 0.0f, peakR = 0.0f;

  for (int i = 0; i < numSamples; ++i) {
    float l = left[i], r = right[i];
    sumL += l * l;
    sumR += r * r;
    sumLR += l * r;
    peakL = std::max(peakL, std::abs(l));
    peakR = std::max(peakR, std::abs(r));
  }

  float rmsL = std::sqrt(sumL / (float)numSamples);
  float rmsR = std::sqrt(sumR / (float)numSamples);

  float denom = std::sqrt(sumL * sumR);
  float correlation = denom > 1e-10f ? sumLR / denom : 0.0f;

  auto smooth = [](float& s, float raw, float atk, float rel) {
    s = raw > s ? s + atk * (raw - s) : s + rel * (raw - s);
  };

  smooth(smoothedRmsL_, rmsL, attackCoeff_, releaseCoeff_);
  smooth(smoothedRmsR_, rmsR, attackCoeff_, releaseCoeff_);
  smooth(smoothedPeakL_, peakL, attackCoeff_, releaseCoeff_);
  smooth(smoothedPeakR_, peakR, attackCoeff_, releaseCoeff_);
  smooth(smoothedCorrelation_, correlation, attackCoeff_, releaseCoeff_);

  analysis.rmsLeft.store(smoothedRmsL_, std::memory_order_relaxed);
  analysis.rmsRight.store(smoothedRmsR_, std::memory_order_relaxed);
  analysis.peakLeft.store(smoothedPeakL_, std::memory_order_relaxed);
  analysis.peakRight.store(smoothedPeakR_, std::memory_order_relaxed);
  analysis.correlation.store(smoothedCorrelation_, std::memory_order_relaxed);

  float rmsMax = std::max(smoothedRmsL_, smoothedRmsR_);
  float peakMax = std::max(smoothedPeakL_, smoothedPeakR_);
  float crest = (rmsMax > 1e-6f) ? 20.0f * std::log10(peakMax / rmsMax) : 0.0f;
  analysis.crest.store(crest, std::memory_order_relaxed);

  // --- Waveform snapshot ---
  float step = (float)numSamples / (float)AudioAnalysis::kWaveformSize;
  for (int i = 0; i < AudioAnalysis::kWaveformSize; ++i) {
    int idx = std::min((int)(i * step), numSamples - 1);
    float mono = (left[idx] + right[idx]) * 0.5f;
    analysis.waveform[i].store(mono, std::memory_order_relaxed);
  }

  // --- XY scope ---
  float xyStep = (float)numSamples / (float)AudioAnalysis::kXYScopeSize;
  for (int i = 0; i < AudioAnalysis::kXYScopeSize; ++i) {
    int idx = std::min((int)(i * xyStep), numSamples - 1);
    analysis.xyScope[i * 2].store(left[idx], std::memory_order_relaxed);
    analysis.xyScope[i * 2 + 1].store(right[idx], std::memory_order_relaxed);
  }

  // --- FFT accumulation (per channel) ---
  for (int i = 0; i < numSamples; ++i) {
    fftDataL_[(size_t)fftIndex_] = left[i];
    fftDataR_[(size_t)fftIndex_] = right[i];
    ++fftIndex_;

    if (fftIndex_ >= kFFTSize) {
      fftIndex_ = 0;
      computeSpectrum(fftDataL_, smoothedSpectrumL_, analysis.spectrumL);
      computeSpectrum(fftDataR_, smoothedSpectrumR_, analysis.spectrumR);
    }
  }

  // --- Performance ---
  auto endTime = std::chrono::high_resolution_clock::now();
  float us = std::chrono::duration<float, std::micro>(endTime - startTime).count();
  analysis.processBlockUs.store(us, std::memory_order_relaxed);

  float blockDurationUs = (float)numSamples / (float)sampleRate_ * 1e6f;
  float load = blockDurationUs > 0.0f ? (us / blockDurationUs) * 100.0f : 0.0f;
  analysis.cpuLoad.store(load, std::memory_order_relaxed);
}

void ExampleProcessor::computeSpectrum(
    std::array<float, kFFTSize * 2>& fftData,
    std::array<float, AudioAnalysis::kNumBands>& smoothed,
    std::array<std::atomic<float>, AudioAnalysis::kNumBands>& output) {

  window_.multiplyWithWindowingTable(fftData.data(), (size_t)kFFTSize);

  for (int i = kFFTSize; i < kFFTSize * 2; ++i)
    fftData[(size_t)i] = 0.0f;

  fft_.performRealOnlyForwardTransform(fftData.data());

  constexpr int numBands = AudioAnalysis::kNumBands;
  constexpr float minFreq = 20.0f;
  constexpr float maxFreq = 20000.0f;

  float bandMagnitudes[numBands] = {};
  int bandCounts[numBands] = {};

  float binWidth = (float)sampleRate_ / (float)kFFTSize;

  for (int bin = 1; bin < kFFTSize / 2; ++bin) {
    float freq = bin * binWidth;
    if (freq < minFreq || freq > maxFreq) continue;

    float logPos = std::log2(freq / minFreq) / std::log2(maxFreq / minFreq);
    int band = std::clamp((int)(logPos * numBands), 0, numBands - 1);

    float re = fftData[(size_t)(bin * 2)];
    float im = fftData[(size_t)(bin * 2 + 1)];
    float mag = std::sqrt(re * re + im * im) / (float)kFFTSize;

    bandMagnitudes[band] += mag;
    bandCounts[band]++;
  }

  for (int i = 0; i < numBands; ++i) {
    float avg = bandCounts[i] > 0 ? bandMagnitudes[i] / bandCounts[i] : 0.0f;
    float dB = avg > 1e-8f ? 20.0f * std::log10(avg) : -90.0f;
    float normalized = std::clamp((dB + 90.0f) / 90.0f, 0.0f, 1.0f);

    float& s = smoothed[(size_t)i];
    float coeff = normalized > s ? specAttackCoeff_ : specReleaseCoeff_;
    s += coeff * (normalized - s);

    output[i].store(s, std::memory_order_relaxed);
  }
}

void ExampleProcessor::resetParameterToDefault(const juce::String& paramId) {
  if (auto* param = apvts.getParameter(paramId))
    param->setValueNotifyingHost(param->getDefaultValue());
}

void ExampleProcessor::getStateInformation(juce::MemoryBlock& destData) {
  auto state = apvts.copyState();
  std::unique_ptr<juce::XmlElement> xml(state.createXml());
  copyXmlToBinary(*xml, destData);
}

void ExampleProcessor::setStateInformation(const void* data, int sizeInBytes) {
  std::unique_ptr<juce::XmlElement> xml(getXmlFromBinary(data, sizeInBytes));
  if (xml && xml->hasTagName(apvts.state.getType()))
    apvts.replaceState(juce::ValueTree::fromXml(*xml));
}

juce::AudioProcessorEditor* ExampleProcessor::createEditor() {
  return new ExampleEditor(*this);
}

juce::AudioProcessor* JUCE_CALLTYPE createPluginFilter() {
  return new ExampleProcessor();
}

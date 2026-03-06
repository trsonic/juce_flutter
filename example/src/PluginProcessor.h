#pragma once
#include <juce_audio_processors/juce_audio_processors.h>
#include <juce_dsp/juce_dsp.h>
#include <atomic>
#include <array>
#include <chrono>

//==============================================================================
/// Audio analysis data shared between audio thread and UI thread.
/// Written lock-free from processBlock, read from editor timer.
struct AudioAnalysis {
  static constexpr int kNumBands = 32;
  static constexpr int kWaveformSize = 128;
  static constexpr int kXYScopeSize = 256;

  // Levels.
  std::atomic<float> rmsLeft{0.0f};
  std::atomic<float> rmsRight{0.0f};
  std::atomic<float> peakLeft{0.0f};
  std::atomic<float> peakRight{0.0f};
  std::atomic<float> crest{0.0f};

  // Correlation (-1 = out of phase, 0 = uncorrelated, +1 = correlated).
  std::atomic<float> correlation{0.0f};

  // Spectrum bands (log-spaced, 32 bands from ~20Hz to ~20kHz).
  std::array<std::atomic<float>, kNumBands> spectrumL{};
  std::array<std::atomic<float>, kNumBands> spectrumR{};

  // Waveform snapshot (last buffer, downsampled).
  std::array<std::atomic<float>, kWaveformSize> waveform{};

  // XY scope (interleaved L,R pairs for Lissajous display).
  std::array<std::atomic<float>, kXYScopeSize * 2> xyScope{};

  // Performance metrics.
  std::atomic<float> processBlockUs{0.0f};
  std::atomic<int> blockSize{0};
  std::atomic<float> sampleRate{44100.0f};
  std::atomic<float> cpuLoad{0.0f};
};

//==============================================================================
class ExampleProcessor : public juce::AudioProcessor {
 public:
  ExampleProcessor();
  ~ExampleProcessor() override = default;

  void prepareToPlay(double sampleRate, int samplesPerBlock) override;
  void releaseResources() override;
  void processBlock(juce::AudioBuffer<float>&, juce::MidiBuffer&) override;

  juce::AudioProcessorEditor* createEditor() override;
  bool hasEditor() const override { return true; }

  const juce::String getName() const override { return "Flutter Plugin Example"; }
  bool acceptsMidi() const override { return false; }
  bool producesMidi() const override { return false; }
  double getTailLengthSeconds() const override { return 0.0; }

  int getNumPrograms() override { return 1; }
  int getCurrentProgram() override { return 0; }
  void setCurrentProgram(int) override {}
  const juce::String getProgramName(int) override { return {}; }
  void changeProgramName(int, const juce::String&) override {}

  void getStateInformation(juce::MemoryBlock& destData) override;
  void setStateInformation(const void* data, int sizeInBytes) override;

  /// Reset a parameter to its default value.
  void resetParameterToDefault(const juce::String& paramId);

  AudioAnalysis analysis;

  // Parameter state — single source of truth.
  juce::AudioProcessorValueTreeState apvts;

  static juce::AudioProcessorValueTreeState::ParameterLayout createParameterLayout();

 private:
  // FFT: order 12 = 4096 points (~10Hz bins at 44.1k).
  static constexpr int kFFTOrder = 12;
  static constexpr int kFFTSize = 1 << kFFTOrder;

  juce::dsp::FFT fft_{kFFTOrder};
  juce::dsp::WindowingFunction<float> window_{
      kFFTSize, juce::dsp::WindowingFunction<float>::hann};

  std::array<float, kFFTSize * 2> fftDataL_{};
  std::array<float, kFFTSize * 2> fftDataR_{};
  int fftIndex_ = 0;

  double sampleRate_ = 44100.0;

  // Smoothing time constants (seconds). Adjust these to taste.
  static constexpr float kAttackTime = 0.005f;
  static constexpr float kReleaseTime = 0.150f;
  static constexpr float kSpectrumAttack = 0.010f;
  static constexpr float kSpectrumRelease = 0.100f;

  float attackCoeff_ = 0.0f;
  float releaseCoeff_ = 0.0f;
  float specAttackCoeff_ = 0.0f;
  float specReleaseCoeff_ = 0.0f;

  float smoothedRmsL_ = 0.0f, smoothedRmsR_ = 0.0f;
  float smoothedPeakL_ = 0.0f, smoothedPeakR_ = 0.0f;
  float smoothedCorrelation_ = 0.0f;
  std::array<float, AudioAnalysis::kNumBands> smoothedSpectrumL_{};
  std::array<float, AudioAnalysis::kNumBands> smoothedSpectrumR_{};

  // IIR filters for LP/HP/BP.
  juce::dsp::ProcessorDuplicator<juce::dsp::IIR::Filter<float>,
                                  juce::dsp::IIR::Coefficients<float>> lpFilter_, hpFilter_;

  void computeSpectrum(std::array<float, kFFTSize * 2>& fftData,
                       std::array<float, AudioAnalysis::kNumBands>& smoothed,
                       std::array<std::atomic<float>, AudioAnalysis::kNumBands>& output);

  JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(ExampleProcessor)
};

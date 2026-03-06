/*******************************************************************************
 * FlutterComponent — Implementation.
 ******************************************************************************/

#include "FlutterComponent.h"
#include "FlutterBridge.h"
#include "FlutterRenderer.h"

namespace juce_flutter {

//==============================================================================
struct FlutterComponent::Impl {
  std::unique_ptr<FlutterRenderer> renderer;
  std::unique_ptr<FlutterBridge> bridge;
  RenderMode renderMode = RenderMode::automatic;
  int targetFps = 60;
  bool engineRunning = false;
  bool nativeHandlerRegistered = false;
};

//==============================================================================
FlutterComponent::FlutterComponent() : impl_(std::make_unique<Impl>()) {}

FlutterComponent::~FlutterComponent() { shutdown(); }

//==============================================================================
bool FlutterComponent::loadFromBundle(
    const juce::String& appFrameworkPath, const juce::String& assetsPath,
    const juce::String& flutterFrameworkPath) {
  if (impl_->engineRunning) return true;

  impl_->renderer = FlutterRenderer::create(impl_->renderMode);
  if (!impl_->renderer) return false;

  if (!impl_->renderer->initialize(appFrameworkPath, assetsPath,
                                   flutterFrameworkPath)) {
    return false;
  }

  impl_->bridge = std::make_unique<FlutterBridge>(impl_->renderer.get());
  impl_->engineRunning = true;

  // Start polling for peer availability to attach the child panel.
  startTimerHz(impl_->targetFps);
  return true;
}

bool FlutterComponent::loadFromPluginBundle() {
  auto paths = FlutterBundleResolver::resolveFromPlugin();
  if (!paths.valid) return false;

  return loadFromBundle(paths.appFrameworkPath, paths.assetsPath,
                        paths.flutterFrameworkPath);
}

void FlutterComponent::shutdown() {
  if (!impl_->engineRunning) return;

  stopTimer();
  impl_->bridge.reset();        // Destroy channel before engine shutdown.
  if (impl_->renderer)
    impl_->renderer->shutdown(); // Engine shutdown after bridge teardown.
  impl_->renderer.reset();
  impl_->engineRunning = false;
}

bool FlutterComponent::isEngineRunning() const {
  return impl_->engineRunning;
}

void FlutterComponent::setRenderMode(RenderMode mode) {
  jassert(!impl_->engineRunning);
  impl_->renderMode = mode;
}

void FlutterComponent::setTargetFps(int fps) {
  impl_->targetFps = fps;
  if (isTimerRunning()) startTimerHz(fps);
}

FlutterBridge* FlutterComponent::getBridge() const {
  return impl_->bridge.get();
}

//==============================================================================
void FlutterComponent::paint(juce::Graphics& g) {
  if (!impl_->engineRunning || !impl_->renderer) {
    g.fillAll(juce::Colour(0xFF0A0A18));
    g.setColour(juce::Colour(0xFF606080));
    g.setFont(14.0f);
    g.drawText("Flutter UI loading...", getLocalBounds(),
               juce::Justification::centred);
    return;
  }

  impl_->renderer->paint(g, getLocalBounds());
}

void FlutterComponent::resized() {
  if (impl_->renderer) {
    impl_->renderer->setSize(getWidth(), getHeight());
    impl_->renderer->updatePosition();
  }
}

//==============================================================================
// Input forwarding

void FlutterComponent::mouseDown(const juce::MouseEvent& e) {
  if (impl_->renderer)
    impl_->renderer->sendMouseEvent(e.position, true, false);
}

void FlutterComponent::mouseUp(const juce::MouseEvent& e) {
  if (impl_->renderer)
    impl_->renderer->sendMouseEvent(e.position, false, true);
}

void FlutterComponent::mouseDrag(const juce::MouseEvent& e) {
  if (impl_->renderer) impl_->renderer->sendMouseEvent(e.position, true, false);
}

void FlutterComponent::mouseMove(const juce::MouseEvent& e) {
  if (impl_->renderer)
    impl_->renderer->sendMouseEvent(e.position, false, false);
}

void FlutterComponent::mouseWheelMove(const juce::MouseEvent& e,
                                      const juce::MouseWheelDetails& w) {
  if (impl_->renderer) impl_->renderer->sendScrollEvent(e.position, w.deltaX, w.deltaY);
}

bool FlutterComponent::keyPressed(const juce::KeyPress& key) {
  if (impl_->renderer) return impl_->renderer->sendKeyEvent(key);
  return false;
}

//==============================================================================
void FlutterComponent::timerCallback() {
  if (!impl_->engineRunning || !impl_->renderer) return;

  // Try to attach the child panel once we have a peer.
  impl_->renderer->attachToComponent(this);

  // Register native handler once the engine is running.
  if (!impl_->nativeHandlerRegistered && impl_->renderer->getNativeEngine()) {
    if (impl_->bridge) {
      impl_->bridge->registerNativeHandler();
      impl_->nativeHandlerRegistered = true;
    }
  }

  // Update child panel position to track this component.
  impl_->renderer->updatePosition();

  // Repaint while panel isn't attached yet (shows status text).
  if (impl_->renderer->needsRepaint()) {
    repaint();
  }
}

}  // namespace juce_flutter

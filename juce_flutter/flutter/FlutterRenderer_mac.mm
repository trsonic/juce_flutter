/*******************************************************************************
 * FlutterRenderer_mac — macOS Metal renderer via child NSPanel.
 *
 * Flutter's Metal/Impeller pipeline requires being the contentViewController
 * of an NSWindow. We create a borderless NSPanel and attach it as a child
 * of the host window (works with both AppKit and SWELL hosts like REAPER).
 *
 * Critical: FlutterEngine and FlutterViewController creation must be deferred
 * until the JUCE component is on-screen with a peer — creating them during
 * construction blocks the host's run loop.
 ******************************************************************************/

#include "FlutterRenderer.h"
#include "FlutterComponent.h"

#import <Cocoa/Cocoa.h>

#if __has_include(<FlutterMacOS/FlutterMacOS.h>)
 #import <FlutterMacOS/FlutterMacOS.h>
#else
 #import "FlutterMacOS.h"
#endif

#include <dlfcn.h>

namespace juce_flutter {

//==============================================================================
class FlutterRendererMac : public FlutterRenderer {
 public:
  explicit FlutterRendererMac(RenderMode mode) : mode_(mode) {}
  ~FlutterRendererMac() override { shutdown(); }

  //============================================================================
  // Lifecycle

  bool initialize(const juce::String& appFrameworkPath,
                  const juce::String& /*assetsPath*/,
                  const juce::String& /*flutterFrameworkPath*/) override {
    @autoreleasepool {
      // Load App.framework so the Dart AOT snapshot is available.
      NSBundle* appBundle =
          [NSBundle bundleWithPath:juceToNS(appFrameworkPath)];
      if (!appBundle) return false;

      if (![appBundle isLoaded]) {
        NSError* err = nil;
        if (![appBundle loadAndReturnError:&err]) return false;
      }

      // Create project. Passing nil lets Flutter discover App.framework
      // by its bundle identifier (io.flutter.flutter.app).
      FlutterDartProject* project =
          [[FlutterDartProject alloc] initWithPrecompiledDartBundle:nil];

      engine_ = [[FlutterEngine alloc] initWithName:@"juce_flutter"
                                            project:project
                             allowHeadlessExecution:YES];

      // Engine start is deferred to attachToComponent() to avoid
      // blocking the host's main run loop during construction.
      // Note: engineStarted_ remains false until runWithEntrypoint: succeeds.
      running_ = true;
      return true;
    }
  }

  void shutdown() override {
    @autoreleasepool {
      if (childPanel_) {
        NSWindow* parent = childPanel_.parentWindow;
        if (parent) [parent removeChildWindow:childPanel_];
        [childPanel_ close];
        childPanel_ = nil;
      }
      trackedComponent_ = nullptr;
      viewController_ = nil;
      if (engine_) {
        [engine_ shutDownEngine];
        engine_ = nil;
      }
      running_ = false;
    }
  }

  bool isRunning() const override { return running_; }

  //============================================================================
  // Rendering

  void setSize(int width, int height) override {
    if (width <= 0 || height <= 0) return;
    width_ = width;
    height_ = height;
  }

  void paint(juce::Graphics& g, juce::Rectangle<int> bounds) override {
    // Child panel renders directly via Metal — nothing to paint when attached.
    if (childPanel_) return;

    g.fillAll(juce::Colour(0xFF0A0A18));
    if (running_) {
      g.setColour(juce::Colour(0xFF606080));
      g.setFont(14.0f);
      g.drawText(viewController_ ? "Attaching Flutter view..."
                                 : "Starting Flutter engine...",
                 bounds, juce::Justification::centred);
    }
  }

  bool needsRepaint() const override {
    return running_ && !childPanel_;
  }

  //============================================================================
  // Child panel management

  void attachToComponent(juce::Component* component) override {
    if (childPanel_ || !engine_ || !component) return;

    // Deferred engine start + VC creation.
    if (!viewController_) {
      @autoreleasepool {
        if (![engine_ runWithEntrypoint:nil]) return;
        engineStarted_ = true;
        viewController_ = [[FlutterViewController alloc]
            initWithEngine:engine_ nibName:nil bundle:nil];
      }
    }

    @autoreleasepool {
      NSWindow* hostWindow = findHostWindow(component);
      if (!hostWindow) return;

      createChildPanel(hostWindow);
      trackedComponent_ = component;
    }
  }

  void updatePosition() override {
    if (!childPanel_ || !trackedComponent_) return;

    @autoreleasepool {
      auto bounds = trackedComponent_->getScreenBounds();
      int x = bounds.getX();
      int y = bounds.getY();
      int w = bounds.getWidth();
      int h = bounds.getHeight();

      if (w <= 0 || h <= 0) return;

      // Convert JUCE screen coords (top-left origin) to AppKit (bottom-left).
      NSRect screenFrame = [[NSScreen mainScreen] frame];
      CGFloat appKitY = screenFrame.size.height - y - h;

      NSRect newFrame = NSMakeRect(x, appKitY, w, h);
      NSRect currentFrame = childPanel_.frame;

      // Only update if changed (avoids unnecessary redraw).
      if (!NSEqualRects(newFrame, currentFrame)) {
        [childPanel_ setFrame:newFrame display:YES];
      }
    }
  }

  //============================================================================
  // Input forwarding

  void sendMouseEvent(juce::Point<float> position, bool isDown,
                      bool isUp) override {
    @autoreleasepool {
      if (!childPanel_ || !viewController_) return;

      NSView* flutterView = viewController_.view;
      if (!flutterView) return;

      NSPoint pt = NSMakePoint(position.x, height_ - position.y);

      NSEventType type;
      if (isDown)
        type = NSEventTypeLeftMouseDown;
      else if (isUp)
        type = NSEventTypeLeftMouseUp;
      else
        type = NSEventTypeMouseMoved;

      NSEvent* event = [NSEvent
          mouseEventWithType:type
                    location:pt
               modifierFlags:0
                   timestamp:[[NSProcessInfo processInfo] systemUptime]
                windowNumber:[childPanel_ windowNumber]
                     context:nil
                 eventNumber:0
                  clickCount:(isDown || isUp) ? 1 : 0
                    pressure:isDown ? 1.0f : 0.0f];

      if (isDown)
        [flutterView mouseDown:event];
      else if (isUp)
        [flutterView mouseUp:event];
      else
        [flutterView mouseMoved:event];
    }
  }

  void sendScrollEvent(juce::Point<float> position, float deltaX,
                       float deltaY) override {
    @autoreleasepool {
      if (!childPanel_ || !viewController_) return;

      NSView* flutterView = viewController_.view;
      if (!flutterView) return;

      CGEventRef cgEvent = CGEventCreateScrollWheelEvent(
          NULL, kCGScrollEventUnitPixel, 2,
          (int32_t)(deltaY * 120.0f), (int32_t)(deltaX * 120.0f));

      if (cgEvent) {
        NSEvent* event = [NSEvent eventWithCGEvent:cgEvent];
        [flutterView scrollWheel:event];
        CFRelease(cgEvent);
      }
    }
  }

  bool sendKeyEvent(const juce::KeyPress& key) override {
    @autoreleasepool {
      if (!childPanel_ || !viewController_) return false;

      NSView* flutterView = viewController_.view;
      if (!flutterView) return false;

      // Convert JUCE keypress to NSEvent.
      NSString* chars = [NSString stringWithFormat:@"%C",
                         (unichar)key.getTextCharacter()];

      NSEvent* event = [NSEvent
          keyEventWithType:NSEventTypeKeyDown
                  location:NSZeroPoint
             modifierFlags:0
                 timestamp:[[NSProcessInfo processInfo] systemUptime]
              windowNumber:[childPanel_ windowNumber]
                   context:nil
                characters:chars
               charactersIgnoringModifiers:chars
                 isARepeat:NO
                   keyCode:0];

      [flutterView keyDown:event];
      return true;
    }
  }

  //============================================================================
  // Bridge access

  void* getNativeEngine() const override {
    // Only return engine if it's been started (runWithEntrypoint: succeeded).
    return engineStarted_ ? (__bridge void*)engine_ : nullptr;
  }

 private:
  //============================================================================
  // Host window discovery

  NSWindow* findHostWindow(juce::Component* component) {
    // Try JUCE peer first.
    auto* peer = component->getPeer();
    if (!peer) {
      auto* parent = component->getParentComponent();
      while (parent && !parent->getPeer())
        parent = parent->getParentComponent();
      if (parent) peer = parent->getPeer();
    }

    if (peer) {
      NSView* hostView = (NSView*)peer->getNativeHandle();
      if (hostView && hostView.window) return hostView.window;
    }

    // Fallback: find a visible non-panel window.
    for (NSWindow* win in [NSApp windows]) {
      if (win.isVisible && ![win isKindOfClass:[NSPanel class]] &&
          win.frame.size.width > 100) {
        return win;
      }
    }

    return [NSApp keyWindow] ?: [NSApp mainWindow];
  }

  //============================================================================
  // Panel creation

  void createChildPanel(NSWindow* hostWindow) {
    NSRect frame = NSMakeRect(0, 0, width_, height_);

    childPanel_ = [[NSPanel alloc]
        initWithContentRect:frame
                  styleMask:NSWindowStyleMaskBorderless |
                            NSWindowStyleMaskNonactivatingPanel
                    backing:NSBackingStoreBuffered
                      defer:NO];

    childPanel_.contentViewController = viewController_;
    childPanel_.opaque = YES;
    childPanel_.backgroundColor = [NSColor blackColor];
    childPanel_.alphaValue = 1.0;
    childPanel_.hasShadow = NO;
    childPanel_.ignoresMouseEvents = NO;
    childPanel_.acceptsMouseMovedEvents = YES;

    // Ensure Flutter view auto-resizes with the panel.
    NSView* flutterView = viewController_.view;
    flutterView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    flutterView.frame = childPanel_.contentView.bounds;

    @try {
      [hostWindow addChildWindow:childPanel_ ordered:NSWindowAbove];
    } @catch (NSException*) {
      // Fallback: standalone floating window.
      [childPanel_ orderFront:nil];
    }
  }

  //============================================================================
  // Helpers

  static NSString* juceToNS(const juce::String& s) {
    return [NSString stringWithUTF8String:s.toRawUTF8()];
  }

  //============================================================================
  // State

  RenderMode mode_;
  FlutterEngine* engine_ = nil;
  FlutterViewController* viewController_ = nil;
  NSPanel* childPanel_ = nil;
  juce::Component* trackedComponent_ = nullptr;
  bool running_ = false;
  bool engineStarted_ = false;
  int width_ = 800;
  int height_ = 600;
};

//==============================================================================
std::unique_ptr<FlutterRenderer> FlutterRenderer::create(RenderMode mode) {
  return std::make_unique<FlutterRendererMac>(mode);
}

}  // namespace juce_flutter

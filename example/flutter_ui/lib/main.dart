import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'dart:math' as math;

void main() => runApp(const AudioVisualizerApp());

class AudioVisualizerApp extends StatelessWidget {
  const AudioVisualizerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF080810),
      ),
      home: const AudioVisualizerPage(),
    );
  }
}

class AudioVisualizerPage extends StatefulWidget {
  const AudioVisualizerPage({super.key});

  @override
  State<AudioVisualizerPage> createState() => _AudioVisualizerPageState();
}

class _AudioVisualizerPageState extends State<AudioVisualizerPage>
    with SingleTickerProviderStateMixin {
  static const _channel = MethodChannel('com.jahlion.juce_flutter/bridge');

  // Levels.
  double _rmsLeft = 0, _rmsRight = 0;
  double _peakLeft = 0, _peakRight = 0;
  double _crest = 0;
  double _correlation = 0;

  // Spectrum (per channel).
  List<double> _spectrumL = List.filled(32, 0);
  List<double> _spectrumR = List.filled(32, 0);

  // Waveform.
  List<double> _waveform = List.filled(128, 0);

  // XY scope.
  List<double> _xyScope = List.filled(512, 0);

  // C++ performance.
  double _processBlockUs = 0;
  double _cpuLoad = 0;
  double _blockSize = 0;
  double _sampleRate = 44100;

  // Parameters (from JUCE APVTS).
  double _gain = 0;
  double _pan = 0;
  double _mix = 100;
  double _lpFreq = 20000;
  double _hpFreq = 20;
  double _filterType = 0;
  double _bypass = 0;

  // FPS tracking.
  int _frameCount = 0;
  double _fps = 0;
  int _lastFpsTime = 0;
  int _bridgeCallCount = 0;
  double _bridgeCallsPerSec = 0;

  late Ticker _ticker;

  @override
  void initState() {
    super.initState();
    _lastFpsTime = DateTime.now().millisecondsSinceEpoch;
    _ticker = createTicker(_onTick);
    _ticker.start();
    _channel.setMethodCallHandler(_handleMethod);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    _frameCount++;
    final now = DateTime.now().millisecondsSinceEpoch;
    final delta = now - _lastFpsTime;
    if (delta >= 1000) {
      setState(() {
        _fps = _frameCount * 1000.0 / delta;
        _bridgeCallsPerSec = _bridgeCallCount * 1000.0 / delta;
        _frameCount = 0;
        _bridgeCallCount = 0;
        _lastFpsTime = now;
      });
    }
  }

  Future<dynamic> _handleMethod(MethodCall call) async {
    _bridgeCallCount++;
    switch (call.method) {
      case 'parameterChanged':
        final args = call.arguments as Map?;
        if (args == null) return;
        final id = args['id'] as String?;
        final value = (args['value'] as num?)?.toDouble() ?? 0.0;
        setState(() {
          switch (id) {
            case 'rmsLeft': _rmsLeft = value;
            case 'rmsRight': _rmsRight = value;
            case 'peakLeft': _peakLeft = value;
            case 'peakRight': _peakRight = value;
            case 'crest': _crest = value;
            case 'correlation': _correlation = value;
            case 'processBlockUs': _processBlockUs = value;
            case 'cpuLoad': _cpuLoad = value;
            case 'blockSize': _blockSize = value;
            case 'sampleRate': _sampleRate = value;
            case 'gain': _gain = value;
            case 'pan': _pan = value;
            case 'mix': _mix = value;
            case 'lpFreq': _lpFreq = value;
            case 'hpFreq': _hpFreq = value;
            case 'filterType': _filterType = value;
            case 'bypass': _bypass = value;
          }
        });

      case 'spectrum':
        final args = call.arguments as Map?;
        if (args == null) return;
        final left = args['left'] as List?;
        final right = args['right'] as List?;
        if (left != null && left.length == 32 && right != null && right.length == 32) {
          setState(() {
            _spectrumL = left.map((e) => (e as num).toDouble()).toList();
            _spectrumR = right.map((e) => (e as num).toDouble()).toList();
          });
        }

      case 'waveform':
        final samples = (call.arguments as Map?)?['samples'] as List?;
        if (samples != null && samples.length == 128) {
          setState(() {
            _waveform = samples.map((e) => (e as num).toDouble()).toList();
          });
        }

      case 'xyScope':
        final pairs = (call.arguments as Map?)?['pairs'] as List?;
        if (pairs != null && pairs.length == 512) {
          setState(() {
            _xyScope = pairs.map((e) => (e as num).toDouble()).toList();
          });
        }
    }
  }

  void _sendParam(String id, double value) {
    _channel.invokeMethod('setParameter', {'id': id, 'value': value});
  }

  void _resetParam(String id) {
    _channel.invokeMethod('resetParameter', {'id': id});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            // Top row: meters + viz.
            Expanded(
              flex: 5,
              child: Row(
                children: [
                  // Level meters.
                  SizedBox(
                    width: 90,
                    child: _buildPanel('LEVELS', _LevelMeters(
                      rmsL: _rmsLeft, rmsR: _rmsRight,
                      peakL: _peakLeft, peakR: _peakRight,
                    )),
                  ),
                  const SizedBox(width: 8),

                  // Center: waveform + spectrum.
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          flex: 2,
                          child: _buildPanel('WAVEFORM', CustomPaint(
                            painter: WaveformPainter(_waveform, _rmsLeft + _rmsRight),
                            size: Size.infinite,
                          )),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          flex: 3,
                          child: _buildPanel('SPECTRUM  L / R', CustomPaint(
                            painter: SpectrumPainter(_spectrumL, _spectrumR),
                            size: Size.infinite,
                          )),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Right: XY + correlation + stats.
                  SizedBox(
                    width: 180,
                    child: Column(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _buildPanel('XY SCOPE', CustomPaint(
                            painter: XYScopePainter(_xyScope),
                            size: Size.infinite,
                          )),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 46,
                          child: _buildPanel('CORRELATION', _CorrelationMeter(value: _correlation)),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          flex: 2,
                          child: _buildPanel('AUDIO', Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _statRow('RMS L', _dbString(_rmsLeft)),
                                _statRow('RMS R', _dbString(_rmsRight)),
                                _statRow('Peak L', _dbString(_peakLeft)),
                                _statRow('Peak R', _dbString(_peakRight)),
                                _statRow('Crest', '${_crest.toStringAsFixed(1)} dB'),
                                _statRow('Corr', _correlation.toStringAsFixed(3)),
                              ],
                            ),
                          )),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Bottom row: controls + perf.
            SizedBox(
              height: 140,
              child: Row(
                children: [
                  // Controls panel.
                  Expanded(
                    flex: 3,
                    child: _buildPanel('CONTROLS', _ControlPanel(
                      gain: _gain, pan: _pan, mix: _mix,
                      lpFreq: _lpFreq, hpFreq: _hpFreq,
                      filterType: _filterType.round(), bypass: _bypass > 0.5,
                      onParam: _sendParam, onReset: _resetParam,
                    )),
                  ),
                  const SizedBox(width: 8),

                  // Perf panel.
                  SizedBox(
                    width: 180,
                    child: _buildPanel('PERFORMANCE', _PerfStats(
                      fps: _fps, processBlockUs: _processBlockUs,
                      cpuLoad: _cpuLoad, blockSize: _blockSize,
                      sampleRate: _sampleRate, bridgeCallsPerSec: _bridgeCallsPerSec,
                    )),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPanel(String label, Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E1A),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF1A1A30), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
            child: Text(label,
              style: TextStyle(
                fontSize: 8, fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.25),
                letterSpacing: 1.5,
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _statRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(fontSize: 10, color: Colors.white.withValues(alpha: 0.4))),
        Text(value, style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: Color(0xFFE0E0F0))),
      ],
    );
  }

  String _dbString(double linear) {
    if (linear < 1e-6) return '-∞ dBFS';
    double dB = 20 * math.log(linear) / math.ln10;
    return '${dB.toStringAsFixed(1)} dBFS';
  }
}

//==============================================================================
// Control panel — sliders, dropdown, bypass toggle.
// All state is owned by JUCE. Double-click resets to default.

class _ControlPanel extends StatelessWidget {
  final double gain, pan, mix, lpFreq, hpFreq;
  final int filterType;
  final bool bypass;
  final void Function(String, double) onParam;
  final void Function(String) onReset;

  const _ControlPanel({
    required this.gain, required this.pan, required this.mix,
    required this.lpFreq, required this.hpFreq,
    required this.filterType, required this.bypass,
    required this.onParam, required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          // Gain knob.
          _Knob(
            label: 'GAIN', value: gain, min: -60, max: 12, suffix: ' dB',
            onChanged: (v) => onParam('gain', v),
            onReset: () => onReset('gain'),
          ),
          const SizedBox(width: 16),

          // Pan knob.
          _Knob(
            label: 'PAN', value: pan, min: -1, max: 1,
            displayFn: (v) => v < -0.01 ? 'L ${(-v * 100).toStringAsFixed(0)}' :
                             v > 0.01 ? 'R ${(v * 100).toStringAsFixed(0)}' : 'C',
            onChanged: (v) => onParam('pan', v),
            onReset: () => onReset('pan'),
            bipolar: true,
          ),
          const SizedBox(width: 16),

          // Mix knob.
          _Knob(
            label: 'MIX', value: mix, min: 0, max: 100, suffix: '%',
            onChanged: (v) => onParam('mix', v),
            onReset: () => onReset('mix'),
          ),
          const SizedBox(width: 20),

          // Filter section.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Filter type dropdown.
                Row(
                  children: [
                    Text('FILTER', style: TextStyle(fontSize: 8, color: Colors.white.withValues(alpha: 0.25), letterSpacing: 1.2)),
                    const SizedBox(width: 8),
                    _FilterDropdown(
                      value: filterType,
                      onChanged: (v) => onParam('filterType', v.toDouble()),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // LP/HP freq knobs.
                Row(
                  children: [
                    if (filterType == 1 || filterType == 3)
                      _Knob(
                        label: 'LP FREQ', value: lpFreq, min: 20, max: 20000, suffix: ' Hz',
                        isLog: true,
                        onChanged: (v) => onParam('lpFreq', v),
                        onReset: () => onReset('lpFreq'),
                      ),
                    if (filterType == 3) const SizedBox(width: 12),
                    if (filterType == 2 || filterType == 3)
                      _Knob(
                        label: 'HP FREQ', value: hpFreq, min: 20, max: 20000, suffix: ' Hz',
                        isLog: true,
                        onChanged: (v) => onParam('hpFreq', v),
                        onReset: () => onReset('hpFreq'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),

          // Bypass toggle.
          GestureDetector(
            onTap: () => onParam('bypass', bypass ? 0 : 1),
            onDoubleTap: () => onReset('bypass'),
            child: Container(
              width: 48, height: 48,
              decoration: BoxDecoration(
                color: bypass ? const Color(0xFFEF4444).withValues(alpha: 0.3) : const Color(0xFF141420),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: bypass ? const Color(0xFFEF4444) : const Color(0xFF1A1A30)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.power_settings_new, size: 18,
                    color: bypass ? const Color(0xFFEF4444) : Colors.white.withValues(alpha: 0.3)),
                  Text('BYP', style: TextStyle(fontSize: 7,
                    color: bypass ? const Color(0xFFEF4444) : Colors.white.withValues(alpha: 0.25))),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Custom rotary knob with drag-to-rotate, double-click to reset.
/// Arc spans 270° (from 225° to -45°, i.e. 7.5 o'clock to 4.5 o'clock).
class _Knob extends StatefulWidget {
  final String label;
  final double value, min, max;
  final String? suffix;
  final String Function(double)? displayFn;
  final bool isLog;
  final bool bipolar;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;

  const _Knob({
    required this.label, required this.value,
    required this.min, required this.max,
    this.suffix, this.displayFn, this.isLog = false, this.bipolar = false,
    required this.onChanged, required this.onReset,
  });

  @override
  State<_Knob> createState() => _KnobState();
}

class _KnobState extends State<_Knob> {
  double _dragStartY = 0;
  double _dragStartNorm = 0;

  double _toNorm(double v) {
    if (widget.isLog) {
      return (math.log(v.clamp(widget.min, widget.max)) - math.log(widget.min)) /
             (math.log(widget.max) - math.log(widget.min));
    }
    return (v.clamp(widget.min, widget.max) - widget.min) / (widget.max - widget.min);
  }

  double _fromNorm(double n) {
    n = n.clamp(0.0, 1.0);
    if (widget.isLog) return widget.min * math.pow(widget.max / widget.min, n);
    return widget.min + n * (widget.max - widget.min);
  }

  @override
  Widget build(BuildContext context) {
    final norm = _toNorm(widget.value);
    final display = widget.displayFn != null
        ? widget.displayFn!(widget.value)
        : '${widget.value.toStringAsFixed(widget.value == widget.value.roundToDouble() ? 0 : 1)}${widget.suffix ?? ''}';

    return SizedBox(
      width: 64,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(widget.label, style: TextStyle(
            fontSize: 7, color: Colors.white.withValues(alpha: 0.25), letterSpacing: 1)),
          const SizedBox(height: 2),
          GestureDetector(
            onDoubleTap: widget.onReset,
            onVerticalDragStart: (d) {
              _dragStartY = d.localPosition.dy;
              _dragStartNorm = norm;
            },
            onVerticalDragUpdate: (d) {
              final delta = (_dragStartY - d.localPosition.dy) / 120.0;
              widget.onChanged(_fromNorm((_dragStartNorm + delta).clamp(0.0, 1.0)));
            },
            child: SizedBox(
              width: 52, height: 52,
              child: CustomPaint(
                painter: _KnobPainter(
                  normalizedValue: norm,
                  bipolar: widget.bipolar,
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(display, style: const TextStyle(
            fontSize: 9, fontFamily: 'monospace', color: Color(0xFFE0E0F0))),
        ],
      ),
    );
  }
}

class _KnobPainter extends CustomPainter {
  final double normalizedValue;
  final bool bipolar;
  _KnobPainter({required this.normalizedValue, this.bipolar = false});

  static const double _startAngle = 0.75 * math.pi;  // 225° (7:30 position).
  static const double _sweepAngle = 1.5 * math.pi;    // 270° total sweep.

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final radius = math.min(cx, cy) - 4;
    final center = Offset(cx, cy);

    // Track (background arc).
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      _startAngle, _sweepAngle, false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF1A1A30),
    );

    // Active arc.
    if (bipolar) {
      // Bipolar: draw from center (0.5) outward.
      final mid = 0.5;
      final startNorm = normalizedValue < mid ? normalizedValue : mid;
      final endNorm = normalizedValue < mid ? mid : normalizedValue;
      final arcStart = _startAngle + startNorm * _sweepAngle;
      final arcSweep = (endNorm - startNorm) * _sweepAngle;

      if (arcSweep.abs() > 0.01) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          arcStart, arcSweep, false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5
            ..strokeCap = StrokeCap.round
            ..shader = const LinearGradient(
              colors: [Color(0xFF6366F1), Color(0xFFEC4899)],
            ).createShader(Rect.fromCircle(center: center, radius: radius)),
        );
      }
    } else {
      // Unipolar: draw from start.
      final activeSweep = normalizedValue * _sweepAngle;
      if (activeSweep > 0.01) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          _startAngle, activeSweep, false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5
            ..strokeCap = StrokeCap.round
            ..shader = const LinearGradient(
              colors: [Color(0xFF6366F1), Color(0xFFEC4899)],
            ).createShader(Rect.fromCircle(center: center, radius: radius)),
        );
      }
    }

    // Knob body.
    canvas.drawCircle(center, radius - 6, Paint()..color = const Color(0xFF141420));
    canvas.drawCircle(center, radius - 6, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0xFF2A2A40));

    // Pointer line.
    final pointerAngle = _startAngle + normalizedValue * _sweepAngle;
    final innerR = radius - 14;
    final outerR = radius - 7;
    canvas.drawLine(
      Offset(cx + innerR * math.cos(pointerAngle), cy + innerR * math.sin(pointerAngle)),
      Offset(cx + outerR * math.cos(pointerAngle), cy + outerR * math.sin(pointerAngle)),
      Paint()
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFE0E0F0),
    );

    // Glow on the active arc tip.
    final tipX = cx + radius * math.cos(pointerAngle);
    final tipY = cy + radius * math.sin(pointerAngle);
    canvas.drawCircle(Offset(tipX, tipY), 3, Paint()
      ..color = const Color(0xFFEC4899).withValues(alpha: 0.4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
  }

  @override
  bool shouldRepaint(_KnobPainter old) =>
      old.normalizedValue != normalizedValue || old.bipolar != bipolar;
}

class _FilterDropdown extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _FilterDropdown({required this.value, required this.onChanged});

  static const _labels = ['Off', 'Low Pass', 'High Pass', 'Band Pass'];

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF141420),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFF1A1A30)),
      ),
      child: DropdownButton<int>(
        value: value.clamp(0, 3),
        dropdownColor: const Color(0xFF141420),
        underline: const SizedBox(),
        isDense: true,
        style: const TextStyle(fontSize: 10, color: Color(0xFFE0E0F0)),
        items: List.generate(4, (i) => DropdownMenuItem(value: i, child: Text(_labels[i]))),
        onChanged: (v) { if (v != null) onChanged(v); },
      ),
    );
  }
}

//==============================================================================
// Level meters.

class _LevelMeters extends StatelessWidget {
  final double rmsL, rmsR, peakL, peakR;
  const _LevelMeters({required this.rmsL, required this.rmsR,
                       required this.peakL, required this.peakR});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 26, child: CustomPaint(painter: _DbScalePainter(), size: Size.infinite)),
          const SizedBox(width: 4),
          Expanded(child: _MeterBar(rms: rmsL, peak: peakL, label: 'L')),
          const SizedBox(width: 3),
          Expanded(child: _MeterBar(rms: rmsR, peak: peakR, label: 'R')),
        ],
      ),
    );
  }
}

class _MeterBar extends StatelessWidget {
  final double rms, peak;
  final String label;
  const _MeterBar({required this.rms, required this.peak, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: CustomPaint(painter: _MeterBarPainter(rms: rms, peak: peak), size: Size.infinite)),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.5))),
      ],
    );
  }
}

class _MeterBarPainter extends CustomPainter {
  final double rms, peak;
  _MeterBarPainter({required this.rms, required this.peak});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(3)),
      Paint()..color = const Color(0xFF141420),
    );

    double dbToY(double linear) {
      if (linear < 1e-6) return size.height;
      double dB = 20 * math.log(linear) / math.ln10;
      double normalized = ((dB + 60) / 60).clamp(0, 1);
      return size.height * (1 - normalized);
    }

    final rmsY = dbToY(rms);
    if (rmsY < size.height) {
      final rmsRect = RRect.fromRectAndRadius(
        Rect.fromLTRB(1, rmsY, size.width - 1, size.height), const Radius.circular(2));
      final gradient = LinearGradient(
        begin: Alignment.bottomCenter, end: Alignment.topCenter,
        colors: const [Color(0xFF22C55E), Color(0xFF22C55E), Color(0xFFFBBF24), Color(0xFFEF4444)],
        stops: const [0.0, 0.5, 0.8, 1.0],
      );
      canvas.drawRRect(rmsRect, Paint()..shader = gradient.createShader(Offset.zero & size));
    }

    final peakY = dbToY(peak);
    if (peakY < size.height - 2) {
      canvas.drawRect(Rect.fromLTWH(1, peakY, size.width - 2, 2), Paint()
        ..color = peak > 0.891 ? const Color(0xFFEF4444) : const Color(0xFFFFFFFF).withValues(alpha: 0.7));
    }
  }

  @override
  bool shouldRepaint(_MeterBarPainter old) => true;
}

class _DbScalePainter extends CustomPainter {
  static const _marks = [0, -6, -12, -18, -24, -36, -48, -60];

  @override
  void paint(Canvas canvas, Size size) {
    final style = TextStyle(fontSize: 8, color: Colors.white.withValues(alpha: 0.3), fontFamily: 'monospace');
    for (final db in _marks) {
      final normalized = ((db + 60) / 60).clamp(0.0, 1.0);
      final y = size.height * (1 - normalized);
      canvas.drawLine(Offset(size.width - 4, y), Offset(size.width, y),
        Paint()..color = Colors.white.withValues(alpha: 0.15)..strokeWidth = 0.5);
      final tp = TextPainter(text: TextSpan(text: '$db', style: style), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_DbScalePainter old) => false;
}

//==============================================================================
// XY Scope.

class XYScopePainter extends CustomPainter {
  final List<double> pairs;
  XYScopePainter(this.pairs);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final scale = math.min(cx, cy) * 0.85;

    final gridPaint = Paint()..color = Colors.white.withValues(alpha: 0.06)..strokeWidth = 0.5;
    canvas.drawLine(Offset(cx, 0), Offset(cx, size.height), gridPaint);
    canvas.drawLine(Offset(0, cy), Offset(size.width, cy), gridPaint);
    canvas.drawLine(Offset(cx - scale, cy - scale), Offset(cx + scale, cy + scale), gridPaint);
    canvas.drawLine(Offset(cx - scale, cy + scale), Offset(cx + scale, cy - scale), gridPaint);

    if (pairs.length < 4) return;
    final paint = Paint()..style = PaintingStyle.fill;
    final numPoints = pairs.length ~/ 2;
    for (int i = 0; i < numPoints; i++) {
      final l = pairs[i * 2], r = pairs[i * 2 + 1];
      final x = cx + (l - r) * 0.5 * scale;
      final y = cy - (l + r) * 0.5 * scale;
      final t = i / numPoints;
      paint.color = Color.lerp(const Color(0xFF6366F1), const Color(0xFFEC4899), t)!.withValues(alpha: 0.15 + t * 0.6);
      canvas.drawCircle(Offset(x, y), 1.2, paint);
    }
  }

  @override
  bool shouldRepaint(XYScopePainter old) => true;
}

//==============================================================================
// Correlation meter.

class _CorrelationMeter extends StatelessWidget {
  final double value;
  const _CorrelationMeter({required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: CustomPaint(painter: _CorrelationPainter(value), size: Size.infinite),
    );
  }
}

class _CorrelationPainter extends CustomPainter {
  final double value;
  _CorrelationPainter(this.value);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, cy = size.height / 2, cx = w / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, cy - 4, w, 8), const Radius.circular(4)),
      Paint()..color = const Color(0xFF141420));
    final markPaint = Paint()..color = Colors.white.withValues(alpha: 0.15)..strokeWidth = 0.5;
    for (final v in [-1.0, -0.5, 0.0, 0.5, 1.0]) {
      canvas.drawLine(Offset(cx + v * (w / 2 - 4), cy - 8), Offset(cx + v * (w / 2 - 4), cy + 8), markPaint);
    }
    final ix = cx + value.clamp(-1, 1) * (w / 2 - 4);
    final color = value < 0
        ? Color.lerp(const Color(0xFFEF4444), const Color(0xFFFBBF24), (value + 1))!
        : Color.lerp(const Color(0xFFFBBF24), const Color(0xFF22C55E), value)!;
    canvas.drawCircle(Offset(ix, cy), 5, Paint()..color = color);
    canvas.drawCircle(Offset(ix, cy), 5, Paint()..color = color.withValues(alpha: 0.3)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));

    final style = TextStyle(fontSize: 8, color: Colors.white.withValues(alpha: 0.3));
    void drawLabel(String text, double x) {
      final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(x - tp.width / 2, cy + 10));
    }
    drawLabel('-1', 4); drawLabel('0', cx); drawLabel('+1', w - 4);
  }

  @override
  bool shouldRepaint(_CorrelationPainter old) => old.value != value;
}

//==============================================================================
// Performance stats.

class _PerfStats extends StatelessWidget {
  final double fps, processBlockUs, cpuLoad, blockSize, sampleRate, bridgeCallsPerSec;
  const _PerfStats({
    required this.fps, required this.processBlockUs, required this.cpuLoad,
    required this.blockSize, required this.sampleRate, required this.bridgeCallsPerSec,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _perfRow('FPS', fps.toStringAsFixed(0), fps < 30 ? const Color(0xFFEF4444) : const Color(0xFF22C55E)),
          _perfRow('DSP', '${processBlockUs.toStringAsFixed(0)} µs', null),
          _perfRow('CPU', '${cpuLoad.toStringAsFixed(1)}%',
            cpuLoad > 50 ? const Color(0xFFEF4444) : cpuLoad > 20 ? const Color(0xFFFBBF24) : null),
          _perfRow('BUF', '${blockSize.toInt()}', null),
          _perfRow('SR', '${(sampleRate / 1000).toStringAsFixed(1)} kHz', null),
          _perfRow('MSG', '${bridgeCallsPerSec.toStringAsFixed(0)} /s', null),
        ],
      ),
    );
  }

  Widget _perfRow(String label, String value, Color? accent) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(fontSize: 8, color: Colors.white.withValues(alpha: 0.3), letterSpacing: 1)),
        Text(value, style: TextStyle(fontSize: 10, fontFamily: 'monospace',
          color: accent ?? const Color(0xFFE0E0F0), fontWeight: accent != null ? FontWeight.w700 : FontWeight.w400)),
      ],
    );
  }
}

//==============================================================================
// Waveform painter.

class WaveformPainter extends CustomPainter {
  final List<double> samples;
  final double energy;
  WaveformPainter(this.samples, this.energy);

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty) return;
    final t = energy.clamp(0.0, 1.0);
    final color = Color.lerp(const Color(0xFF6366F1), const Color(0xFFEC4899), t)!;

    if (t > 0.1) {
      canvas.drawPath(_buildPath(size), Paint()..style = PaintingStyle.stroke..strokeWidth = 4.0
        ..color = color.withValues(alpha: 0.15)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
    }
    canvas.drawPath(_buildPath(size), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round..color = color);
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2),
      Paint()..color = Colors.white.withValues(alpha: 0.06)..strokeWidth = 0.5);
  }

  Path _buildPath(Size size) {
    final path = Path();
    final midY = size.height / 2;
    final stepX = size.width / (samples.length - 1);
    for (int i = 0; i < samples.length; i++) {
      final x = i * stepX, y = midY - samples[i] * midY * 0.9;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    return path;
  }

  @override
  bool shouldRepaint(WaveformPainter old) => true;
}

//==============================================================================
// Spectrum painter — dual channel overlay.

class SpectrumPainter extends CustomPainter {
  final List<double> bandsL, bandsR;
  SpectrumPainter(this.bandsL, this.bandsR);

  static final _bandFreqs = List.generate(32, (i) => 20.0 * math.pow(20000.0 / 20.0, i / 31.0));

  static String _freqLabel(double hz) {
    if (hz >= 1000) return '${(hz / 1000).toStringAsFixed(hz >= 10000 ? 0 : 1)}k';
    return hz.toStringAsFixed(0);
  }

  static const _dbMarks = [0, -12, -24, -36, -48, -60, -78, -90];

  @override
  void paint(Canvas canvas, Size size) {
    if (bandsL.isEmpty) return;

    const leftMargin = 30.0;
    const bottomMargin = 16.0;
    final plotW = size.width - leftMargin;
    final plotH = size.height - bottomMargin;

    // dB grid.
    final gridPaint = Paint()..color = Colors.white.withValues(alpha: 0.06)..strokeWidth = 0.5;
    final dbStyle = TextStyle(fontSize: 7, color: Colors.white.withValues(alpha: 0.25), fontFamily: 'monospace');
    for (final db in _dbMarks) {
      final normalized = ((db + 90) / 90).clamp(0.0, 1.0);
      final y = plotH * (1 - normalized);
      canvas.drawLine(Offset(leftMargin, y), Offset(size.width, y), gridPaint);
      final tp = TextPainter(text: TextSpan(text: '$db', style: dbStyle), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(leftMargin - tp.width - 3, y - tp.height / 2));
    }

    final n = bandsL.length;
    final barWidth = plotW / n - 2;
    final gap = 2.0;
    final halfBar = barWidth / 2;

    // Draw L and R side by side within each band slot.
    for (int i = 0; i < n; i++) {
      final x = leftMargin + i * (barWidth + gap) + gap / 2;
      final hL = bandsL[i] * plotH;
      final hR = bandsR[i] * plotH;

      // L bar (left half) — indigo.
      if (hL > 1) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, plotH - hL, halfBar - 0.5, hL), const Radius.circular(1)),
          Paint()..color = const Color(0xFF6366F1));
      }

      // R bar (right half) — pink.
      if (hR > 1) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x + halfBar + 0.5, plotH - hR, halfBar - 0.5, hR), const Radius.circular(1)),
          Paint()..color = const Color(0xFFEC4899));
      }
    }

    // Frequency labels.
    final freqStyle = TextStyle(fontSize: 7, color: Colors.white.withValues(alpha: 0.25), fontFamily: 'monospace');
    final labelIndices = [0, 4, 8, 12, 16, 20, 24, 28, 31];
    for (final i in labelIndices) {
      if (i >= n) continue;
      final x = leftMargin + i * (barWidth + gap) + barWidth / 2;
      final label = _freqLabel(_bandFreqs[i]);
      final tp = TextPainter(text: TextSpan(text: label, style: freqStyle), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(x - tp.width / 2, plotH + 2));
    }
  }

  @override
  bool shouldRepaint(SpectrumPainter old) => true;
}

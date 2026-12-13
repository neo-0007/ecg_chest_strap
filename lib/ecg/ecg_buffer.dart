import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../ble/ecg_protocol.dart';

/// Fixed-size ring buffer of ECG samples (mV). O(1) push, no list shifting.
class EcgRingBuffer {
  final int capacity;
  final Float32List _data;
  int _head = 0; // index where the NEXT sample will be written
  int _count = 0;

  /// Total samples ever pushed (used to keep the ECG grid aligned while scrolling).
  int totalPushed = 0;

  EcgRingBuffer(this.capacity) : _data = Float32List(capacity);

  int get length => _count;

  void push(double mv) {
    _data[_head] = mv;
    _head = (_head + 1) % capacity;
    if (_count < capacity) _count++;
    totalPushed++;
  }

  /// i = 0 is the oldest sample, i = length-1 the newest.
  double at(int i) {
    final start = (_head - _count + capacity) % capacity;
    return _data[(start + i) % capacity];
  }

  void clear() {
    _head = 0;
    _count = 0;
    totalPushed = 0;
  }
}

/// Decouples BLE arrival rate (bursts of 10 samples ~25x/s) from display rate.
///
/// BLE packets go into a FIFO. A frame ticker calls [advance] every frame; it
/// releases samples into the ring buffer at exactly 250 Hz of wall-clock time,
/// and exposes the fractional sample position so the trace scrolls smoothly.
/// Listen to this object (ChangeNotifier) to repaint - NOT per sample.
class EcgPlayback extends ChangeNotifier {
  final EcgRingBuffer buffer;
  final Queue<double> _fifo = ListQueue<double>();

  /// Playback starts once this many samples are queued (jitter cushion, ~120 ms).
  static const int _prebuffer = 30;
  /// If the FIFO grows beyond this (~0.4 s) we drain faster to catch up.
  static const int _maxLatency = 100;
  /// Hard cap so a stalled UI can never grow memory without bound.
  static const int _fifoHardCap = 2500;

  bool _playing = false;
  double _debt = 0; // fractional samples owed
  Duration? _lastTick;

  /// 0..1: how far we are into the next sample interval (for smooth scrolling).
  double fraction = 0;

  EcgPlayback(this.buffer);

  int get queuedSamples => _fifo.length;

  void addSamples(List<double> mv) {
    for (final v in mv) {
      _fifo.addLast(v);
    }
    while (_fifo.length > _fifoHardCap) {
      _fifo.removeFirst();
    }
  }

  /// Call once per frame with the Ticker's elapsed time.
  void advance(Duration elapsed) {
    final dtSec = _lastTick == null
        ? 0.0
        : (elapsed - _lastTick!).inMicroseconds / 1e6;
    _lastTick = elapsed;

    if (!_playing) {
      if (_fifo.length >= _prebuffer) _playing = true;
    } else if (_fifo.isEmpty) {
      _playing = false; // underrun: wait for the cushion to refill
      _debt = 0;
    }

    if (_playing) {
      // Clamp dt so a long pause (tab in background) doesn't dump the FIFO at once.
      final dt = dtSec.clamp(0.0, 0.1);
      double rate = kEcgSampleRateHz.toDouble();
      if (_fifo.length > _maxLatency) rate *= 1.5; // catch up gently
      _debt += dt * rate;
      while (_debt >= 1 && _fifo.isNotEmpty) {
        buffer.push(_fifo.removeFirst());
        _debt -= 1;
      }
      if (_fifo.isEmpty) _debt = 0;
      fraction = _debt.clamp(0.0, 0.999);
    }
    notifyListeners();
  }

  void reset() {
    _fifo.clear();
    buffer.clear();
    _playing = false;
    _debt = 0;
    fraction = 0;
    _lastTick = null;
  }
}

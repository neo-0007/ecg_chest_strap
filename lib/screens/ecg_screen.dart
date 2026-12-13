import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../ble/ble_service.dart';
import '../ble/ecg_protocol.dart';
import '../ecg/ecg_buffer.dart';
import '../widgets/connection_status.dart';
import '../widgets/device_list.dart';
import '../widgets/ecg_chart.dart';

class EcgScreen extends StatefulWidget {
  const EcgScreen({super.key});
  @override
  State<EcgScreen> createState() => _EcgScreenState();
}

class _EcgScreenState extends State<EcgScreen> with SingleTickerProviderStateMixin {
  final BleService _ble = BleService();
  late EcgPlayback _playback;
  late final Ticker _ticker;
  StreamSubscription? _sub;
  double _windowSeconds = 5; // 5 / 10 / 15

  @override
  void initState() {
    super.initState();
    _playback = _newPlayback();
    // BLE samples (bursty, ~25 packets/s) -> FIFO inside playback.
    _sub = _ble.samples.listen((b) => _playback.addSamples(b.millivolts));
    // One ticker = one callback per display frame (~60 FPS), independent of BLE.
    _ticker = createTicker((elapsed) => _playback.advance(elapsed))..start();
  }

  EcgPlayback _newPlayback() =>
      EcgPlayback(EcgRingBuffer((_windowSeconds * kEcgSampleRateHz).round()));

  void _setWindow(double s) {
    final old = _playback;
    setState(() {
      _windowSeconds = s;
      _playback = _newPlayback();
    });
    old.dispose();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sub?.cancel();
    _ble.dispose();
    _playback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Real-Time ECG')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // Only this block rebuilds on BLE state changes (rare events).
          ListenableBuilder(
            listenable: _ble,
            builder: (context, _) {
              final connected = _ble.isConnected;
              final busy = _ble.state == EcgLinkState.connecting ||
                  _ble.state == EcgLinkState.reconnecting;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    FilledButton.icon(
                      onPressed: (connected || busy || _ble.state == EcgLinkState.scanning)
                          ? null
                          : _ble.startScan,
                      icon: const Icon(Icons.search),
                      label: const Text('Scan'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: (connected || busy) ? _ble.disconnect : null,
                      icon: const Icon(Icons.bluetooth_disabled),
                      label: const Text('Disconnect'),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  if (!connected)
                    DeviceList(
                      results: _ble.scanResults,
                      busy: busy,
                      onConnect: (r) {
                        _playback.reset();
                        _ble.connect(r.device);
                      },
                    ),
                ],
              );
            },
          ),
          ConnectionStatus(ble: _ble, playback: _playback),
          const SizedBox(height: 8),
          Row(children: [
            const Text('Window: '),
            const SizedBox(width: 8),
            SegmentedButton<double>(
              segments: const [
                ButtonSegment(value: 5, label: Text('5 s')),
                ButtonSegment(value: 10, label: Text('10 s')),
                ButtonSegment(value: 15, label: Text('15 s')),
              ],
              selected: {_windowSeconds},
              onSelectionChanged: (s) => _setWindow(s.first),
            ),
          ]),
          const SizedBox(height: 8),
          EcgChart(playback: _playback, windowSeconds: _windowSeconds),
          const SizedBox(height: 8),
          const Text(
            'Visualization / debugging prototype with simulated data. '
            'Not a medical device; not for diagnosis.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ],
      ),
    );
  }
}

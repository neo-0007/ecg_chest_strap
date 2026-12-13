import 'dart:async';

import 'package:flutter/material.dart';

import '../ble/ble_service.dart';
import '../ble/ecg_protocol.dart';
import '../ecg/ecg_buffer.dart';

/// Status + statistics. Refreshes 4x/second on its own timer, so BLE packets
/// (25/s) never trigger a rebuild of this widget or of the rest of the page.
class ConnectionStatus extends StatefulWidget {
  final BleService ble;
  final EcgPlayback playback;
  const ConnectionStatus({super.key, required this.ble, required this.playback});

  @override
  State<ConnectionStatus> createState() => _ConnectionStatusState();
}

class _ConnectionStatusState extends State<ConnectionStatus> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ble = widget.ble;
    final buf = widget.playback.buffer;
    final name = ble.device == null ? '-' : (ble.device!.platformName.isNotEmpty ? ble.device!.platformName : kEcgDeviceName);
    final style = Theme.of(context).textTheme.bodyMedium;
    Widget row(String k, String v) => Text('$k: $v', style: style);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            row('Status', ble.statusMessage),
            row('Device', name),
            row('Sampling rate', '$kEcgSampleRateHz Hz'),
            row('Packets received', '${ble.packetsReceived}'),
            row('Packets lost', '${ble.packetsLost}'
                '   (out-of-order ${ble.packetsOutOfOrder}, malformed ${ble.malformedPackets})'),
            row('Buffered samples', '${buf.length} / ${buf.capacity}'
                '   (queue ${widget.playback.queuedSamples})'),
            if (ble.lastError.isNotEmpty)
              Text('Last error: ${ble.lastError}',
                  style: style?.copyWith(color: Colors.red.shade700)),
          ],
        ),
      ),
    );
  }
}

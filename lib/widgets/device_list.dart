import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../ble/ble_service.dart';
import '../ble/ecg_protocol.dart';

/// Shows discovered BLE devices; tap "Connect" on one (ECG-Nano is highlighted).
class DeviceList extends StatelessWidget {
  final List<ScanResult> results;
  final bool busy;
  final void Function(ScanResult) onConnect;
  const DeviceList({super.key, required this.results, required this.busy, required this.onConnect});

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('No devices yet. Press "Scan" and pick ECG-Nano in the Chrome chooser.'),
      );
    }
    return Column(
      children: [
        for (final r in results)
          Card(
            color: BleService.deviceLabel(r) == kEcgDeviceName ? Colors.green.shade50 : null,
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.bluetooth),
              title: Text(BleService.deviceLabel(r)),
              subtitle: Text('${r.device.remoteId}   RSSI ${r.rssi}'),
              trailing: FilledButton(
                onPressed: busy ? null : () => onConnect(r),
                child: const Text('Connect'),
              ),
            ),
          ),
      ],
    );
  }
}

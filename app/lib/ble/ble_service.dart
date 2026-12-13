// ============================================================================
// ble_service.dart
//
// BLE connection layer with extensive debugging.
//
// Flow:
// Scan -> Connect -> Discover Services -> Subscribe -> Decode -> ECG Samples
//
// Platforms: Flutter Web (Chrome) and Android
// Package: flutter_blue_plus 1.x
// ============================================================================

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../ecg/ecg_sample.dart';
import 'ecg_protocol.dart';

enum EcgLinkState {
  idle,
  scanning,
  connecting,
  connected,
  reconnecting,
  disconnected,
}

class BleService extends ChangeNotifier {
  final EcgConverter converter;

  BleService({this.converter = const EcgConverter()}) {
    _log('================================================');
    _log('BLE SERVICE INITIALIZED');
    _log('Platform: ${kIsWeb ? "WEB" : "ANDROID / NATIVE"}');
    _log('Flutter runtime: ${kIsWeb ? "Flutter Web" : "Native"}');
    _log('ECG Service UUID: $kEcgServiceUuid');
    _log('ECG Characteristic UUID: $kEcgDataCharUuid');
    _log('================================================');

    _initializeDebugListeners();
  }

  // ========================================================================
  // DEBUGGING
  // ========================================================================

  void _log(String message) {
    debugPrint('[BLE DEBUG ${DateTime.now().toIso8601String()}] $message');
  }

  void _logError(String location, Object error, [StackTrace? stack]) {
    debugPrint('');
    debugPrint('!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!');
    debugPrint('BLE ERROR');
    debugPrint('Location : $location');
    debugPrint('Platform : ${kIsWeb ? "WEB" : "NATIVE"}');
    debugPrint('Error    : $error');
    debugPrint('!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!');

    if (stack != null) {
      debugPrint('STACK TRACE:');
      debugPrintStack(stackTrace: stack);
    }

    debugPrint('');
  }

  void _initializeDebugListeners() {
    _log('Initializing Bluetooth debug listeners');

    // Bluetooth adapter state.
    _adapterSub = FlutterBluePlus.adapterState.listen(
      (BluetoothAdapterState adapterState) {
        _log('BLUETOOTH ADAPTER STATE: $adapterState');
      },
      onError: (Object e, StackTrace st) {
        _logError('adapterState stream', e, st);
      },
    );

    // Scan state.
    _isScanningSub = FlutterBluePlus.isScanning.listen(
      (scanning) {
        _log('BLUETOOTH SCANNING STATE: $scanning');

        if (!scanning && state == EcgLinkState.scanning) {
          _log('Scan finished automatically');

          _setState(
            EcgLinkState.idle,
            'Scan finished: ${scanResults.length} device(s) found',
          );
        }
      },
      onError: (Object e, StackTrace st) {
        _logError('isScanning stream', e, st);
      },
    );
  }

  // ========================================================================
  // PUBLIC DATA STREAM
  // ========================================================================

  final _samplesCtrl = StreamController<EcgSampleBatch>.broadcast();

  Stream<EcgSampleBatch> get samples => _samplesCtrl.stream;

  // ========================================================================
  // STATE
  // ========================================================================

  EcgLinkState state = EcgLinkState.idle;

  String statusMessage = 'Not connected';

  List<ScanResult> scanResults = [];

  BluetoothDevice? device;

  String lastError = '';

  // ========================================================================
  // STATISTICS
  // ========================================================================

  final SequenceTracker tracker = SequenceTracker();

  int packetsReceived = 0;
  int malformedPackets = 0;

  int get packetsLost => tracker.lost;

  int get packetsOutOfOrder => tracker.outOfOrder;

  int samplesPerPacket = 10;

  double _lastMv = 0;

  bool get isConnected => state == EcgLinkState.connected;

  // ========================================================================
  // INTERNALS
  // ========================================================================

  StreamSubscription? _scanSub;
  StreamSubscription? _isScanningSub;
  StreamSubscription? _adapterSub;
  StreamSubscription? _connSub;
  StreamSubscription? _notifySub;

  Timer? _reconnectTimer;

  bool _userDisconnect = false;

  int _reconnectAttempts = 0;

  static const int _maxReconnectAttempts = 5;

  void _setState(EcgLinkState s, String msg) {
    _log('STATE CHANGE: $state -> $s');
    _log('STATUS MESSAGE: $msg');

    state = s;
    statusMessage = msg;

    notifyListeners();
  }

  void resetStats() {
    _log('Resetting ECG statistics');

    packetsReceived = 0;
    malformedPackets = 0;

    tracker
      ..lost = 0
      ..outOfOrder = 0
      ..reset();

    lastError = '';
    _lastMv = 0;
  }

  // ========================================================================
  // SCANNING
  // ========================================================================

  Future<void> startScan() async {
    _log('');
    _log('============================================');
    _log('STARTING BLE SCAN');
    _log('============================================');

    if (state == EcgLinkState.scanning) {
      _log('Scan already running. Ignoring request.');
      return;
    }

    lastError = '';
    scanResults = [];

    _setState(EcgLinkState.scanning, 'Scanning...');

    // Cancel previous listener.
    _log('Cancelling previous scan subscription');

    await _scanSub?.cancel();

    // Listen to scan results BEFORE starting scan.
    _log('Registering scanResults listener');

    _scanSub = FlutterBluePlus.onScanResults.listen(
      (results) {
        // Feeds the device list in the UI: list EVERY device, sorted so
        // ECG-Nano is first, then named devices, then unnamed ones
        // (strongest signal first within each group).
        final list = List<ScanResult>.of(results);

        int rank(ScanResult r) {
          final name = BleService.deviceLabel(r);
          if (name == kEcgDeviceName) return 0;
          if (name != '(unnamed)') return 1;
          return 2;
        }

        list.sort((a, b) {
          final c = rank(a).compareTo(rank(b));
          return c != 0 ? c : b.rssi.compareTo(a.rssi);
        });

        scanResults = list;
        notifyListeners();

        _log('Scan results received: ${results.length}');
      },
      onError: (error) {
        _logError('onScanResults', error);
      },
    );

    _log('Scan results listener registered successfully');

    try {
      // ---------------------------------------------------------------
      // Scan diagnostics
      // ---------------------------------------------------------------

      _log('Checking Bluetooth adapter state');

      _log('ECG service UUID: $kEcgServiceUuid');

      _log('Scan timeout: 10 seconds');

      _log('Platform: ${kIsWeb ? "WEB" : "NATIVE"}');

      _log('Starting FlutterBluePlus.startScan()');

      // ---------------------------------------------------------------
      // Start BLE scan
      // ---------------------------------------------------------------

      // Web: Chrome's chooser needs the service filter so the Nano is
      // accessible. Android: no filter, list every device.
      await FlutterBluePlus.startScan(
        withServices: kIsWeb ? [Guid(kEcgServiceUuid)] : const [],
        webOptionalServices: [Guid(kEcgServiceUuid)],
        timeout: const Duration(seconds: 15),
      );

      _log('startScan() returned successfully');

      _log('Waiting for scan results...');
    } catch (e, st) {
      lastError = 'Scan failed: $e';

      _logError('FlutterBluePlus.startScan()', e, st);

      _setState(EcgLinkState.idle, 'Scan failed: $e');
    }

    _log('START SCAN METHOD COMPLETED');

    _log('============================================');
  }

  Future<void> stopScan() async {
    _log('Stopping BLE scan');

    try {
      await FlutterBluePlus.stopScan();

      _log('BLE scan stopped successfully');
    } catch (e, st) {
      _logError('stopScan()', e, st);
    }
  }

  static String deviceLabel(ScanResult r) {
    final adv = r.advertisementData.advName;

    if (adv.isNotEmpty) {
      return adv;
    }

    if (r.device.platformName.isNotEmpty) {
      return r.device.platformName;
    }

    return '(unnamed)';
  }

  // ========================================================================
  // CONNECTION
  // ========================================================================

  Future<void> connect(BluetoothDevice d) async {
    _log('');
    _log('============================================');
    _log('CONNECT REQUEST RECEIVED');
    _log('============================================');

    _userDisconnect = false;

    _reconnectAttempts = 0;

    _reconnectTimer?.cancel();

    device = d;

    _log('Selected device: ${d.remoteId}');

    _log('Device platform name: ${d.platformName}');

    resetStats();

    await _connectInternal();
  }

  Future<void> _connectInternal() async {
    final d = device;

    if (d == null) {
      _log('ERROR: No Bluetooth device selected');
      return;
    }

    _log('');
    _log('========== CONNECTION PROCESS ==========');

    _setState(
      _reconnectAttempts > 0
          ? EcgLinkState.reconnecting
          : EcgLinkState.connecting,
      _reconnectAttempts > 0
          ? 'Reconnecting (attempt $_reconnectAttempts)...'
          : 'Connecting...',
    );

    try {
      // ---------------------------------------------------------------
      // Stop scanning
      // ---------------------------------------------------------------

      _log('Stopping any active scan');

      await stopScan();

      // ---------------------------------------------------------------
      // Cancel old subscriptions
      // ---------------------------------------------------------------

      _log('Cancelling previous connection subscription');

      await _connSub?.cancel();

      _log('Cancelling previous notification subscription');

      await _notifySub?.cancel();

      _notifySub = null;

      // Arduino restarts sequence numbers at 0.
      tracker.reset();

      // ---------------------------------------------------------------
      // Connect
      // ---------------------------------------------------------------

      _log('Connecting to device: ${d.remoteId}');

      _log('Connection timeout: 15 seconds');

      _log('Requested MTU: ${kIsWeb ? "Browser managed" : "247"}');

      await d.connect(
        timeout: const Duration(seconds: 15),
        mtu: kIsWeb ? null : 247,
      );

      _log('DEVICE CONNECTED SUCCESSFULLY');

      // ---------------------------------------------------------------
      // Connection state listener
      // ---------------------------------------------------------------

      _log('Registering connectionState listener');

      _connSub = d.connectionState.listen(
        (s) {
          _log('DEVICE CONNECTION STATE: $s');

          if (s == BluetoothConnectionState.disconnected &&
              state == EcgLinkState.connected) {
            _log('DEVICE LINK LOST');

            _handleLinkLoss();
          }
        },
        onError: (Object e, StackTrace st) {
          _logError('connectionState stream', e, st);
        },
      );

      // ---------------------------------------------------------------
      // Discover services
      // ---------------------------------------------------------------

      _log('Starting GATT service discovery');

      final services = await d.discoverServices();

      _log('Discovered ${services.length} services');

      for (final service in services) {
        _log('''
SERVICE UUID: ${service.uuid}
CHARACTERISTICS: ${service.characteristics.length}
''');

        for (final characteristic in service.characteristics) {
          _log('''
CHARACTERISTIC UUID: ${characteristic.uuid}
READ: ${characteristic.properties.read}
WRITE: ${characteristic.properties.write}
WRITE WITHOUT RESPONSE: ${characteristic.properties.writeWithoutResponse}
NOTIFY: ${characteristic.properties.notify}
INDICATE: ${characteristic.properties.indicate}
''');
        }
      }

      // ---------------------------------------------------------------
      // Find ECG service
      // ---------------------------------------------------------------

      _log('Searching for ECG service');

      final ecgGuid = Guid(kEcgServiceUuid);

      final svc = services.where((s) => s.uuid == ecgGuid).toList();

      if (svc.isEmpty) {
        throw Exception(
          'ECG service $kEcgServiceUuid not found. '
          'Discovered ${services.length} services.',
        );
      }

      _log('ECG SERVICE FOUND');

      // ---------------------------------------------------------------
      // Find ECG characteristic
      // ---------------------------------------------------------------

      _log('Searching for ECG characteristic');

      final chGuid = Guid(kEcgDataCharUuid);

      final chars = svc.first.characteristics
          .where((c) => c.uuid == chGuid)
          .toList();

      if (chars.isEmpty) {
        throw Exception('ECG characteristic $kEcgDataCharUuid not found');
      }

      final ch = chars.first;

      _log('ECG CHARACTERISTIC FOUND');

      _log('Notify supported: ${ch.properties.notify}');

      if (!ch.properties.notify) {
        throw Exception('ECG characteristic does not support notifications');
      }

      // ---------------------------------------------------------------
      // Subscribe BEFORE enabling notifications
      // ---------------------------------------------------------------

      _log('Registering ECG notification listener');

      _notifySub = ch.onValueReceived.listen(
        (data) {
          _log('ECG NOTIFICATION RECEIVED');

          _log('Notification bytes: ${data.length}');

          _log('Raw packet: $data');

          _onData(data);
        },
        onError: (Object e, StackTrace st) {
          lastError = 'Notify stream error: $e';

          _logError('onValueReceived stream', e, st);
        },
      );

      _log('Notification listener registered');

      // ---------------------------------------------------------------
      // Enable notifications
      // ---------------------------------------------------------------

      _log('Enabling ECG notifications');

      try {
        await ch.setNotifyValue(true);

        _log('Notifications enabled successfully');
      } catch (e, st) {
        _logError('setNotifyValue(true)', e, st);

        if (!kIsWeb) {
          rethrow;
        }

        _log(
          'Web notification enable error caught. '
          'Waiting to verify notification delivery.',
        );
      }

      // ---------------------------------------------------------------
      // Connected
      // ---------------------------------------------------------------

      _reconnectAttempts = 0;

      _setState(EcgLinkState.connected, 'Connected');

      _log('========== CONNECTION SUCCESSFUL ==========');
    } catch (e, st) {
      lastError = '$e';

      _logError('_connectInternal()', e, st);

      await _notifySub?.cancel();

      _notifySub = null;

      try {
        _log('Disconnecting after connection failure');

        await d.disconnect();
      } catch (disconnectError, disconnectStack) {
        _logError(
          'Disconnect after connection failure',
          disconnectError,
          disconnectStack,
        );
      }

      _setState(EcgLinkState.disconnected, 'Connection failed: $e');

      _scheduleReconnect();
    }
  }

  // ========================================================================
  // LINK LOSS
  // ========================================================================

  void _handleLinkLoss() {
    _log('Handling BLE link loss');

    _notifySub?.cancel();

    _notifySub = null;

    _setState(EcgLinkState.disconnected, 'Link lost');

    _scheduleReconnect();
  }

  // ========================================================================
  // RECONNECTION
  // ========================================================================

  void _scheduleReconnect() {
    _log('Reconnection requested');

    if (_userDisconnect) {
      _log('User disconnected manually. No reconnection.');
      return;
    }

    if (device == null) {
      _log('No device available for reconnection');
      return;
    }

    if (_reconnectAttempts >= _maxReconnectAttempts) {
      _log('Maximum reconnection attempts reached');

      _setState(
        EcgLinkState.disconnected,
        'Disconnected (gave up after $_maxReconnectAttempts attempts)',
      );

      return;
    }

    _reconnectAttempts++;

    final delay = Duration(seconds: 1 + _reconnectAttempts);

    _log('Reconnection attempt: $_reconnectAttempts');

    _log('Next attempt in ${delay.inSeconds} seconds');

    _reconnectTimer?.cancel();

    _reconnectTimer = Timer(delay, () {
      _log('Executing reconnection attempt');

      _connectInternal();
    });
  }

  // ========================================================================
  // MANUAL DISCONNECTION
  // ========================================================================

  Future<void> disconnect() async {
    _log('Manual disconnect requested');

    _userDisconnect = true;

    _reconnectTimer?.cancel();

    _log('Cancelling notification subscription');

    await _notifySub?.cancel();

    _notifySub = null;

    _log('Cancelling connection subscription');

    await _connSub?.cancel();

    _connSub = null;

    try {
      _log('Disconnecting Bluetooth device');

      await device?.disconnect();

      _log('Device disconnected');
    } catch (e, st) {
      _logError('Manual disconnect', e, st);
    }

    _setState(EcgLinkState.disconnected, 'Disconnected');
  }

  // ========================================================================
  // ECG PACKET HANDLING
  // ========================================================================

  void _onData(List<int> data) {
    _log('Processing ECG packet');

    final EcgPacket pkt;

    try {
      pkt = decodeEcgPacket(data);
    } on EcgPacketException catch (e, st) {
      malformedPackets++;

      lastError = e.toString();

      _logError('ECG packet decoding', e, st);

      return;
    }

    _log('Packet sequence: ${pkt.sequence}');

    _log('Samples in packet: ${pkt.rawSamples.length}');

    final gap = tracker.update(pkt.sequence);

    if (gap < 0) {
      _log('Duplicate/out-of-order packet dropped: ${pkt.sequence}');

      return;
    }

    samplesPerPacket = pkt.rawSamples.length;

    // ---------------------------------------------------------------
    // Missing packet handling
    // ---------------------------------------------------------------

    if (gap > 0) {
      _log('PACKET LOSS DETECTED: $gap packet(s)');

      final n = math.min(gap, 50) * samplesPerPacket;

      _log('Inserting $n gap-fill samples');

      _samplesCtrl.add(
        EcgSampleBatch(
          List<double>.filled(n, _lastMv, growable: false),
          isGapFill: true,
        ),
      );
    }

    // ---------------------------------------------------------------
    // ADC -> Millivolts
    // ---------------------------------------------------------------

    final mv = List<double>.generate(
      pkt.rawSamples.length,
      (i) => converter.toMillivolts(pkt.rawSamples[i]),
      growable: false,
    );

    _lastMv = mv.last;

    packetsReceived++;

    _log('ECG PACKET PROCESSED');

    _log('Packets received: $packetsReceived');

    _log('Packets lost: $packetsLost');

    _log('Packets out of order: $packetsOutOfOrder');

    _log('Malformed packets: $malformedPackets');

    _samplesCtrl.add(EcgSampleBatch(mv));
  }

  // ========================================================================
  // DISPOSE
  // ========================================================================

  @override
  void dispose() {
    _log('Disposing BLE service');

    _reconnectTimer?.cancel();

    _scanSub?.cancel();

    _isScanningSub?.cancel();

    _adapterSub?.cancel();

    _connSub?.cancel();

    _notifySub?.cancel();

    _samplesCtrl.close();

    super.dispose();
  }
}

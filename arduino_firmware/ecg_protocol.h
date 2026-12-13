// ============================================================================
//  ecg_protocol.h  -  THE ONE PLACE WHERE THE BLE PROTOCOL IS DEFINED
// ============================================================================
//  The Flutter app (lib/ble/ecg_protocol.dart) mirrors these constants.
//  If you change anything here, change it there too.
//
//  BLE UUIDs
//    Service            : 9f1c0001-5a3e-4c1b-8d52-3b7a1e0c0001
//    ECG data char      : 9f1c0002-5a3e-4c1b-8d52-3b7a1e0c0001  (Notify, Read)
//
//  ECG DATA PACKET  (little-endian, one BLE notification = one packet)
//
//    byte  0      : MAGIC      = 0xEC
//    byte  1      : VERSION    = 0x01
//    byte  2..3   : SEQUENCE   uint16 LE, +1 per packet, wraps 65535 -> 0
//    byte  4      : COUNT      number of samples N in this packet
//    byte  5..    : SAMPLE[0..N-1], each uint16 LE
//
//    Total size = 5 + 2*N bytes   (N = 10  ->  25 bytes)
//
//  SAMPLE ENCODING (raw uint16 -> millivolts)
//    mV = (raw - 32768) / 1000.0
//    i.e. raw 32768 = 0 mV baseline, 1 LSB = 1 microvolt.
//    A future BMD101 driver must produce values in this same encoding
//    (or the VERSION byte should be bumped and the Flutter converter updated).
//
//  Sample rate is fixed at 250 Hz. Sample k of a packet with sequence S
//  has stream index  S*N + k  (as long as N never changes).
// ============================================================================
#pragma once
#include <Arduino.h>

#define ECG_DEVICE_NAME        "ECG-Nano"
#define ECG_SERVICE_UUID       "9f1c0001-5a3e-4c1b-8d52-3b7a1e0c0001"
#define ECG_DATA_CHAR_UUID     "9f1c0002-5a3e-4c1b-8d52-3b7a1e0c0001"

const uint8_t  ECG_PACKET_MAGIC     = 0xEC;
const uint8_t  ECG_PROTOCOL_VERSION = 0x01;
const uint16_t ECG_SAMPLE_RATE_HZ   = 250;

// Samples per notification. 10 samples -> 25-byte packets -> 25 packets/s.
// NOTE: if the BLE ATT MTU stays at the default 23 bytes, only 20 bytes of payload
// fit. In that case set this to 7 (19 bytes); see README troubleshooting.
const uint8_t  ECG_SAMPLES_PER_PACKET = 10;

const uint8_t  ECG_HEADER_SIZE      = 5;
const uint16_t ECG_MAX_PACKET_SIZE  = ECG_HEADER_SIZE + 2 * ECG_SAMPLES_PER_PACKET;

const uint16_t ECG_RAW_ZERO_MV      = 32768;   // raw value that means 0 mV

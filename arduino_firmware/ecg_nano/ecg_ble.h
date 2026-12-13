// ============================================================================
//  ecg_ble.h  -  BLE TRANSMISSION (knows nothing about where samples come from)
// ============================================================================
#pragma once
#include <Arduino.h>
#include <ArduinoBLE.h>
#include "ecg_protocol.h"

static BLEService ecgService(ECG_SERVICE_UUID);
// Variable-length characteristic, max = one full packet. Notify + Read.
static BLECharacteristic ecgDataChar(ECG_DATA_CHAR_UUID, BLERead | BLENotify,
                                     ECG_MAX_PACKET_SIZE, false);

// Starts BLE and begins advertising as "ECG-Nano". Returns false on failure.
bool ecgBleBegin() {
  if (!BLE.begin()) return false;

  BLE.setLocalName(ECG_DEVICE_NAME);
  BLE.setDeviceName(ECG_DEVICE_NAME);
  BLE.setAdvertisedService(ecgService);       // lets scanners filter by service UUID
  ecgService.addCharacteristic(ecgDataChar);
  BLE.addService(ecgService);

  // Ask for a short connection interval (units of 1.25 ms): 7.5-15 ms.
  // The central (Chrome/Android) has the final say.
  BLE.setConnectionInterval(6, 12);

  BLE.advertise();
  return true;
}

// Builds and sends one packet. Returns true if the notification was queued.
bool ecgBleSendPacket(uint16_t seq, const uint16_t* samples, uint8_t count) {
  uint8_t buf[ECG_MAX_PACKET_SIZE];
  buf[0] = ECG_PACKET_MAGIC;
  buf[1] = ECG_PROTOCOL_VERSION;
  buf[2] = seq & 0xFF;            // little-endian
  buf[3] = (seq >> 8) & 0xFF;
  buf[4] = count;
  for (uint8_t i = 0; i < count; i++) {
    buf[ECG_HEADER_SIZE + 2 * i]     = samples[i] & 0xFF;
    buf[ECG_HEADER_SIZE + 2 * i + 1] = (samples[i] >> 8) & 0xFF;
  }
  return ecgDataChar.writeValue(buf, ECG_HEADER_SIZE + 2 * count);
}

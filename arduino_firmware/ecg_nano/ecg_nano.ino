// ============================================================================
//  ecg_nano.ino  -  Arduino Nano 33 BLE single-lead ECG streamer
// ============================================================================
//  Board   : Arduino Nano 33 BLE   (Boards Manager: "Arduino Mbed OS Nano Boards")
//  Library : ArduinoBLE
//
//  Data flow:
//     ecg_source.h  (BMD101 or simulation)  --250 Hz-->  FIFO (ecg_fifo.h)
//        --> groups of 10 samples --> ecg_ble.h --> BLE notification (~25/s)
//
//  Choose the source with ECG_SOURCE_BMD101 in ecg_source.h (1 = real, 0 = sim).
//  Nothing else in this file depends on where the samples come from.
// ============================================================================

// Serial plot of the ECG value streamed to the phone.
//   1 = print every sample that was sent over BLE as "ECG_mV:<value>" (one per line)
//       -> open Tools > Serial Plotter @115200 to see the live trace.
//       The text debug lines are muted so they do not pollute the plot.
//   0 = normal text debug output only.
#ifndef ECG_SERIAL_PLOT
#define ECG_SERIAL_PLOT 1
#endif

#include <ArduinoBLE.h>
#include "ecg_protocol.h"
#include "ecg_source.h"     // also pulls in ecg_fifo.h
#include "ecg_ble.h"

static uint16_t packetBuf[ECG_SAMPLES_PER_PACKET];
static uint16_t sequence = 0;
static bool     wasConnected = false;

static uint32_t packetsSent = 0, sendFailures = 0;
static uint32_t lastReportMs = 0;

void setup() {
  Serial.begin(115200);
  uint32_t t0 = millis();
  while (!Serial && millis() - t0 < 3000) {}

  Serial.print("ECG source: "); Serial.println(ecgSourceName());
  Serial.print("Moving average: ");
#if ECG_FILTER_ENABLE
  Serial.print(ECG_FILTER_TAPS); Serial.println(" taps");
#else
  Serial.println("OFF");
#endif
  ecgSourceBegin();

  if (!ecgBleBegin()) {
    Serial.println("ERROR: BLE.begin() failed");
    while (true) {}
  }
  Serial.print("Advertising as "); Serial.println(ECG_DEVICE_NAME);
  Serial.print("Packet size: ");   Serial.print(ECG_HEADER_SIZE + 2 * ECG_SAMPLES_PER_PACKET);
  Serial.println(" bytes");
}

void loop() {
  // Keep the sensor UART drained: BLE.poll() can take a few milliseconds.
  ecgSourceService();
  BLE.poll();
  ecgSourceService();

  bool connected = BLE.connected();
  if (connected && !wasConnected) {            // new connection: start clean
#if !ECG_SERIAL_PLOT
    Serial.println("Central connected");
#endif
    sequence = 0;
    ecgFifoClear();
  } else if (!connected && wasConnected) {
#if !ECG_SERIAL_PLOT
    Serial.println("Central disconnected, advertising again");
#endif
    BLE.advertise();
  }
  wasConnected = connected;

  if (!connected) {
    ecgFifoClear();                            // nobody listening: discard samples
  } else if (ecgFifoCount() >= ECG_SAMPLES_PER_PACKET) {
    // Peek first, remove only after a successful send: a failed notification is
    // retried with the same samples and the same sequence number (no loss).
    ecgFifoPeek(packetBuf, ECG_SAMPLES_PER_PACKET);
    if (ecgBleSendPacket(sequence, packetBuf, ECG_SAMPLES_PER_PACKET)) {
      ecgFifoDrop(ECG_SAMPLES_PER_PACKET);
      sequence++;                              // uint16, wraps by itself
      packetsSent++;
#if ECG_SERIAL_PLOT
      // Exactly the samples the phone just received, in mV (same formula as the app).
      for (uint8_t i = 0; i < ECG_SAMPLES_PER_PACKET; i++) {
        Serial.print("ECG_mV:");
        Serial.println(((int32_t)packetBuf[i] - ECG_RAW_ZERO_MV) / 1000.0f, 3);
      }
#endif
    } else {
      sendFailures++;
    }
  }

  // ---- low-rate debug output (1 line/second); muted while plotting ----
#if !ECG_SERIAL_PLOT
  if (millis() - lastReportMs >= 1000) {
    lastReportMs = millis();
    Serial.print("connected="); Serial.print(connected);
    Serial.print(" seq=");      Serial.print(sequence);
    Serial.print(" sent=");     Serial.print(packetsSent);
    Serial.print(" failed=");   Serial.print(sendFailures);
    Serial.print(" fifo=");     Serial.print(ecgFifoCount());
    Serial.print(" overflow="); Serial.print(ecgFifoOverflows);
    ecgSourcePrintStatus();
    Serial.println();
  }
#endif
}

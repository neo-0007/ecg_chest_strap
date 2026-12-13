// ============================================================================
//  ecg_fifo.h  -  small FIFO of ECG samples (uint16, protocol encoding)
// ============================================================================
//  The ECG SOURCE pushes samples in at 250 Hz (simulated or from the BMD101).
//  The BLE side takes them out in groups of ECG_SAMPLES_PER_PACKET.
//  This decouples sensor timing from BLE timing: BLE.poll() may stall for a few
//  milliseconds and no sample is lost, because the FIFO simply holds them.
//
//  512 samples = ~2 s of ECG. If it ever fills (BLE link stalled), the OLDEST
//  samples are dropped so the display stays "live" instead of lagging.
// ============================================================================
#pragma once
#include <Arduino.h>

#define ECG_FIFO_CAPACITY 512

static uint16_t ecgFifoBuf[ECG_FIFO_CAPACITY];
static uint16_t ecgFifoTail  = 0;      // index of oldest sample
static uint16_t ecgFifoLen   = 0;
static uint32_t ecgFifoOverflows = 0;  // samples discarded because FIFO was full

void ecgFifoPush(uint16_t v) {
  if (ecgFifoLen >= ECG_FIFO_CAPACITY) {          // full: drop oldest
    ecgFifoTail = (ecgFifoTail + 1) % ECG_FIFO_CAPACITY;
    ecgFifoLen--;
    ecgFifoOverflows++;
  }
  ecgFifoBuf[(ecgFifoTail + ecgFifoLen) % ECG_FIFO_CAPACITY] = v;
  ecgFifoLen++;
}

uint16_t ecgFifoCount() { return ecgFifoLen; }

// Copy the oldest n samples into out[] WITHOUT removing them.
void ecgFifoPeek(uint16_t* out, uint16_t n) {
  for (uint16_t i = 0; i < n; i++)
    out[i] = ecgFifoBuf[(ecgFifoTail + i) % ECG_FIFO_CAPACITY];
}

// Remove the oldest n samples (call after the packet was sent successfully).
void ecgFifoDrop(uint16_t n) {
  if (n > ecgFifoLen) n = ecgFifoLen;
  ecgFifoTail = (ecgFifoTail + n) % ECG_FIFO_CAPACITY;
  ecgFifoLen -= n;
}

void ecgFifoClear() { ecgFifoTail = 0; ecgFifoLen = 0; }

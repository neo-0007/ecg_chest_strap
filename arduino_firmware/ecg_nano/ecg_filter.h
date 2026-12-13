// ============================================================================
//  ecg_filter.h  -  moving-average smoothing stage (runs at 250 Hz)
// ============================================================================
//  Pipeline:   source (250 Hz) -> ecgEmitSample() -> moving average -> FIFO -> BLE
//
//  Both the BMD101 source and the simulation call ecgEmitSample(), so the filter
//  applies to either. Nothing downstream (packet format, Flutter app) changes.
//
//  WHAT THE BMD101 ALREADY DOES (datasheet): built-in 0.5-100 Hz band-pass and a
//  50/60 Hz notch of at least -60 dB. So mains hum and slow baseline drift are
//  already largely removed in hardware. This moving average only adds extra
//  smoothing of residual broadband noise (muscle/EMG, electrode noise).
//
//  CHOOSING THE WINDOW (fs = 250 Hz, y[n] = mean of the last N samples):
//     N   -3 dB freq   R-peak kept   notes
//     1   (off)        100 %
//     3   ~37 Hz       ~95 %         DEFAULT: light smoothing, QRS shape preserved
//     5   ~22 Hz       ~87 %         stronger; also an exact null at 50/100 Hz
//     7   ~16 Hz       ~76 %         heavy; QRS visibly rounded
//  Start with 3; raise it only if the trace is still too noisy, and compare with
//  ECG_FILTER_ENABLE 0 to see what you are giving up.
//
//  Trade-offs: a moving average is a low-pass filter. It lowers the R-peak and
//  rounds sharp edges; the larger N, the more. Delay = (N-1)/2 samples
//  (N = 5 -> 2 samples = 8 ms), constant for all frequencies, so the waveform is
//  not distorted, only shifted.
//
//  Implementation: circular buffer + running integer sum (exact, no drift,
//  O(1) per sample). During the first N-1 samples after boot it averages
//  however many samples it has, so there is no start-up dip.
// ============================================================================
#pragma once
#include <Arduino.h>
#include "ecg_fifo.h"

#ifndef ECG_FILTER_ENABLE
#define ECG_FILTER_ENABLE 0      // 1 = smooth, 0 = pass samples through unchanged
#endif
#ifndef ECG_FILTER_TAPS
#define ECG_FILTER_TAPS 3        // window length N (1..64)
#endif

#if ECG_FILTER_TAPS < 1 || ECG_FILTER_TAPS > 64
#error "ECG_FILTER_TAPS must be between 1 and 64"
#endif

static uint16_t maBuf[ECG_FILTER_TAPS];
static uint8_t  maIdx  = 0;          // next slot to overwrite (oldest sample)
static uint8_t  maFill = 0;          // samples currently held (<= TAPS)
static uint32_t maSum  = 0;          // sum of held samples (TAPS*65535 fits in uint32)

uint16_t ecgFilterSample(uint16_t x) {
  if (maFill == ECG_FILTER_TAPS) maSum -= maBuf[maIdx];   // remove the oldest
  else                           maFill++;                // still warming up
  maBuf[maIdx] = x;
  maSum += x;
  maIdx = (uint8_t)((maIdx + 1) % ECG_FILTER_TAPS);
  return (uint16_t)((maSum + maFill / 2) / maFill);       // rounded mean
}

// Every ECG source hands its finished 250 Hz sample to this function.
void ecgEmitSample(uint16_t x) {
#if ECG_FILTER_ENABLE
  ecgFifoPush(ecgFilterSample(x));
#else
  ecgFifoPush(x);
#endif
}

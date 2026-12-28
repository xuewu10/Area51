# Build 22 · 10 Hz display target

Version 1.5.4 (22), based on Build 21. Default display target is now 10 Hz (100 ms) on the ground and in flight; first launch migrates the old rate preference to 10 Hz. The existing 5/10 Hz setting remains available, and actual render/transport time counts toward the interval. Only changed frames (or bounded startup primes) are sent, without overlapping sends. The glasses IMU remains sampled at 30 Hz. Actual end-to-end latency depends on DAT transport, rendering, and hardware; verify on the ground before flying.

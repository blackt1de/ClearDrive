# Scores: base-qwen3-14b-think-2026-11-05

**H1 macro-F1: 0.3893**; top-1 accuracy 0.2451 over 102 cases.

**H4 hit rate: 0.2667** (threshold 0.5).

H4 system-level null (fixed generic response, scored the same way): 0.0.

H4 part-level null (fixed generic response naming parts): 0.3333. Read H4 against both nulls, not against the threshold alone.

Latency (s, warm-up and failures excluded): {'n': 132, 'mean': 20.88, 'p50': 18.65, 'p95': 32.8}

| Label | P | R | F1 | Support |
|---|---|---|---|---|
| vacuum_intake_leak | 0.3333 | 0.2857 | 0.3077 | 7 |
| fuel_delivery | 0.8571 | 0.6 | 0.7059 | 10 |
| maf_sensor | 0.5556 | 0.4545 | 0.5 | 11 |
| ignition_component | 0.8 | 0.5 | 0.6154 | 8 |
| fuel_injector | 0.6667 | 0.25 | 0.3636 | 8 |
| catalytic_converter | 1.0 | 0.5714 | 0.7273 | 7 |
| oxygen_sensor | 1.0 | 0.5 | 0.6667 | 8 |
| evap_system | 1.0 | 0.5714 | 0.7273 | 7 |
| valve_timing_air_aux | 1.0 | 0.125 | 0.2222 | 8 |
| air_fuel_metering_other | 0.5 | 0.1111 | 0.1818 | 9 |
| ignition_system_sensor | 0.0 | 0.0 | 0.0 | 8 |
| emissions_control_other | 1.0 | 0.1667 | 0.2857 | 6 |
| idle_speed_auxiliary | 1.0 | 0.1667 | 0.2857 | 6 |
| control_module | 0.0 | 0.0 | 0.0 | 7 |
| transmission | 1.0 | 0.1429 | 0.25 | 7 |

Unmapped LIKELY CAUSES (text present, no taxonomy label): 70
Cases with no saved response: 0 []
Failed calls: {'failed': 0, 'calls': 132, 'share': 0.0, 'limit': 0.05, 'gate': 'PASS', 'case_ids': []}

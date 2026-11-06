# Scores: ft-qwen3-14b-v1-2026-11-05

**H1 macro-F1: 0.2328**; top-1 accuracy 0.1569 over 102 cases.

**H4 hit rate: 0.4** (threshold 0.5).

H4 system-level null (fixed generic response, scored the same way): 0.0.

H4 part-level null (fixed generic response naming parts): 0.3333. Read H4 against both nulls, not against the threshold alone.

Latency (s, warm-up and failures excluded): {'n': 132, 'mean': 13.25, 'p50': 13.29, 'p95': 18.41}

| Label | P | R | F1 | Support |
|---|---|---|---|---|
| vacuum_intake_leak | 0.2 | 0.1429 | 0.1667 | 7 |
| fuel_delivery | 1.0 | 0.4 | 0.5714 | 10 |
| maf_sensor | 0.5 | 0.3636 | 0.4211 | 11 |
| ignition_component | 1.0 | 0.25 | 0.4 | 8 |
| fuel_injector | 1.0 | 0.125 | 0.2222 | 8 |
| catalytic_converter | 1.0 | 0.4286 | 0.6 | 7 |
| oxygen_sensor | 1.0 | 0.5 | 0.6667 | 8 |
| evap_system | 1.0 | 0.2857 | 0.4444 | 7 |
| valve_timing_air_aux | 0.0 | 0.0 | 0.0 | 8 |
| air_fuel_metering_other | 0.0 | 0.0 | 0.0 | 9 |
| ignition_system_sensor | 0.0 | 0.0 | 0.0 | 8 |
| emissions_control_other | 0.0 | 0.0 | 0.0 | 6 |
| idle_speed_auxiliary | 0.0 | 0.0 | 0.0 | 6 |
| control_module | 0.0 | 0.0 | 0.0 | 7 |
| transmission | 0.0 | 0.0 | 0.0 | 7 |

Unmapped LIKELY CAUSES (text present, no taxonomy label): 82
Cases with no saved response: 0 []
Failed calls: {'failed': 0, 'calls': 132, 'share': 0.0, 'limit': 0.05, 'gate': 'PASS', 'case_ids': []}

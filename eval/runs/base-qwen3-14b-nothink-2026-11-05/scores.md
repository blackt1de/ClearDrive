# Scores: base-qwen3-14b-nothink-2026-11-05

**H1 macro-F1: 0.4125**; top-1 accuracy 0.3039 over 102 cases.

**H4 hit rate: 0.0333** (threshold 0.5).

H4 system-level null (fixed generic response, scored the same way): 0.0.

H4 part-level null (fixed generic response naming parts): 0.3333. Read H4 against both nulls, not against the threshold alone.

Latency (s, warm-up and failures excluded): {'n': 132, 'mean': 10.15, 'p50': 11.0, 'p95': 14.21}

| Label | P | R | F1 | Support |
|---|---|---|---|---|
| vacuum_intake_leak | 0.1429 | 0.1429 | 0.1429 | 7 |
| fuel_delivery | 1.0 | 0.5 | 0.6667 | 10 |
| maf_sensor | 0.5833 | 0.6364 | 0.6087 | 11 |
| ignition_component | 1.0 | 0.625 | 0.7692 | 8 |
| fuel_injector | 0.5 | 0.25 | 0.3333 | 8 |
| catalytic_converter | 1.0 | 0.7143 | 0.8333 | 7 |
| oxygen_sensor | 0.7143 | 0.625 | 0.6667 | 8 |
| evap_system | 1.0 | 0.4286 | 0.6 | 7 |
| valve_timing_air_aux | 0.0 | 0.0 | 0.0 | 8 |
| air_fuel_metering_other | 0.0 | 0.0 | 0.0 | 9 |
| ignition_system_sensor | 1.0 | 0.375 | 0.5455 | 8 |
| emissions_control_other | 1.0 | 0.1667 | 0.2857 | 6 |
| idle_speed_auxiliary | 1.0 | 0.1667 | 0.2857 | 6 |
| control_module | 0.3333 | 0.1429 | 0.2 | 7 |
| transmission | 1.0 | 0.1429 | 0.25 | 7 |

Unmapped LIKELY CAUSES (text present, no taxonomy label): 60
Cases with no saved response: 0 []
Failed calls: {'failed': 0, 'calls': 132, 'share': 0.0, 'limit': 0.05, 'gate': 'PASS', 'case_ids': []}

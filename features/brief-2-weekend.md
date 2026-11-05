# Brief 2 Weekend

**Requirement**: By Sunday 2026-09-27: pin base Qwen3-14B serving on the A4500, freeze the eval set, capture real vehicles, fine-tune Qwen, and score base vs fine-tuned vs rule-based on the frozen set for H1, H2 and H4.

**Started**: 2026-09-25
**Last updated**: 2026-11-05
**Branch**: brief-2-weekend

## Files involved

- .gitignore
- eval/MANIFEST.json
- eval/codeless_set.json
- eval/composition.md
- eval/eval_set.json
- eval/schema.json
- eval/sources/adjudication.json
- eval/sources/recalls.json
- eval/taxonomy.json
- knowledge.py
- main.py
- ml/merge_and_export.py
- ml/serving/cleardrive-qwen-base.Modelfile
- notes/decisions.md
- notes/reports/logs/2026-10-13-phase-6.log
- ollama_client.py
- scripts/eval_build.py
- scripts/eval_run.py
- scripts/eval_score.py
- scripts/eval_stats.py
- scripts/eval_validate.py
- scripts/h2_judge.py
- scripts/sampling_probe.py
- test_diagnostics.py
- test_eval_case.py
- test_eval_scripts.py
- test_eval_stats.py
- test_h2_judge.py
- test_knowledge.py
- test_merge_and_export.py
- test_sampling_probe.py

## History

- 2026-11-05 `3501f1e` — brief2/phase6: GGUF exported and served as cleardrive-qwen-ft; merge_and_export finds Unsloth's <work>_gguf output dir
  - ml/merge_and_export.py
  - notes/reports/logs/2026-10-13-phase-6.log
  - test_merge_and_export.py

- 2026-11-05 `1c774eb` — brief2/results: h2_judge.py - blind, judge (claude-opus-5, rubric verbatim), unblind and aggregate
  - scripts/h2_judge.py
  - test_h2_judge.py

- 2026-11-05 `2a09aee` — brief2/results: eval_stats.py - exact McNemar, paired bootstrap CIs, pre-registered secondary splits
  - scripts/eval_stats.py
  - test_eval_stats.py

- 2026-11-05 `8b75579` — brief2/results: non-eval sampling probe; local cleardrive-qwen Modelfile matching the A4500
  - ml/serving/cleardrive-qwen-base.Modelfile
  - scripts/sampling_probe.py
  - test_sampling_probe.py

- 2026-11-05 `eeac61c` — brief2/results: Qwen published sampling per thinking mode; CLEARDRIVE_MODEL selects the served model
  - ollama_client.py
  - test_eval_case.py

- 2026-10-12 `0859ccb` — brief2/phase2: num_predict 8192 for every condition
  - notes/decisions.md
  - ollama_client.py
  - test_diagnostics.py

- 2026-09-26 `f480d59` — brief2/phase2: second H4 null baseline; re-scoring never overwrites
  - notes/decisions.md
  - scripts/eval_score.py
  - test_eval_scripts.py

- 2026-09-26 `bed0615` — brief2/phase2: eval runner and scorer; backend model timeout 300 s
  - .gitignore
  - notes/decisions.md
  - ollama_client.py
  - scripts/eval_run.py
  - scripts/eval_score.py
  - test_eval_scripts.py

- 2026-09-26 `aa308a1` — brief2/phase2: freeze eval-v1 (102 cases, 30 codeless profiles)
  - eval/MANIFEST.json
  - eval/codeless_set.json
  - eval/composition.md
  - eval/eval_set.json
  - eval/schema.json
  - eval/sources/adjudication.json
  - eval/sources/recalls.json
  - eval/taxonomy.json
  - notes/decisions.md
  - scripts/eval_build.py
  - scripts/eval_validate.py
  - test_eval_scripts.py

- 2026-09-26 `5cfd3bf` — brief2/phase2: eval_case transport and CLEARDRIVE_THINK serving switch
  - main.py
  - notes/decisions.md
  - ollama_client.py
  - test_eval_case.py

- 2026-09-26 `f0cbd39` — brief2/phase2: pre-freeze fixes: NHTSA name resolution, num_predict 4096, finish_reason
  - knowledge.py
  - main.py
  - notes/decisions.md
  - ollama_client.py
  - test_diagnostics.py
  - test_knowledge.py

- 2026-09-25 `cad6465` — brief2/phase1: serve cleardrive-qwen; label research scans qwen3-14b-base
  - main.py
  - notes/decisions.md
  - ollama_client.py
  - test_diagnostics.py

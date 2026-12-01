# ClearDrive results, eval-v1 — 2026-11-05

Pre-registration: `notes/decisions.md`, "Results plan for 2026-11-09" and "Fine-tune v1 checkpoint
and chat template", both 2026-11-05, written before any output below existed. Every number here
comes from `results/stats.json` (`scripts/eval_stats.py`) or the runs' `scores.json`
(`scripts/eval_score.py`). Run log: `notes/reports/logs/2026-11-05-results.log`.

## Conditions

All model runs: RTX 5090, Ollama 0.30.9, Q4_K_M GGUF, backend commit `d9ebb11`, frozen eval-v1
(102 coded cases + 30 codeless profiles), output budget 8,192 tokens, Qwen3 model-card sampling.

| Arm | Run id | Model | Thinking | Sampling |
|---|---|---|---|---|
| Fine-tuned (ClearDrive-Qwen v1) | `ft-qwen3-14b-v1-2026-11-05` | `cleardrive-qwen-ft` (Qwen3-14B + 594-step QLoRA) | off | temp 0.7, top_p 0.8, top_k 20 |
| Base, thinking on | `base-qwen3-14b-think-2026-11-05` | `cleardrive-qwen` (Qwen3-14B) | on | temp 0.6, top_p 0.95, top_k 20 |
| Base, thinking off | `base-qwen3-14b-nothink-2026-11-05` | `cleardrive-qwen` (Qwen3-14B) | off | temp 0.7, top_p 0.8, top_k 20 |
| Rule-based lookup | `rulebased-2026-09-26` | code-range → label table | — | — |

Gates (pre-registered: over 5% truncated or failed calls stops a run before scoring):

| Arm | Calls | Failed | Truncated | Latency mean / p50 / p95 (s) |
|---|---|---|---|---|
| Fine-tuned | 132 | 0 | 0 | 13.3 / 13.3 / 18.4 |
| Base, thinking on | 132 | 0 | 2 (1.5%: CL-004, CL-018) | 20.9 / 18.7 / 32.8 |
| Base, thinking off | 132 | 0 | 0 | 10.2 / 11.0 / 14.2 |

This is the first base thinking-on run to pass the gate. Both earlier base runs failed it at
temperature 0.2. The two truncated answers are scored as saved, like every other answer.

## Summary

| | Fine-tuned | Base on | Base off | Rule-based |
|---|---|---|---|---|
| H1 macro-F1 (95% CI) | 0.233 (0.149–0.289) | 0.389 (0.284–0.457) | 0.413 (0.307–0.479) | 0.740 (0.662–0.789) |
| H1 top-1 accuracy | 0.157 | 0.245 | 0.304 | 0.755 |
| H4 hit rate, 30 profiles (95% CI) | 0.400 (0.233–0.567) | 0.267 (0.100–0.433) | 0.033 (0.000–0.100) | 0.000 |
| H2 rubric mean 0–5, 102 coded (95% CI) | 3.24 (3.13–3.34) | 3.16 (3.03–3.28) | 2.75 (2.62–2.86) | 0.00 (0.00–0.00) |

H4 null baselines (fixed generic answers, scored the same way): system-level 0.000, part-level 0.333.
Pre-registered H4 bar: 0.50.

## H1 — fault classification F1

> The fine-tuned model will achieve a higher F1-score on fault classification than both the
> rule-based lookup baseline and the un-tuned base model, measured on an identical frozen
> evaluation set.

Primary (102 cases, paired):

| Fine-tuned vs | macro-F1 diff (95% CI) | Top-1: FT right / other right (discordant) | McNemar p |
|---|---|---|---|
| Base, thinking on | −0.157 (−0.229 to −0.078) | 2 / 11 | 0.023 |
| Base, thinking off | −0.180 (−0.273 to −0.079) | 4 / 19 | 0.003 |
| Rule-based | −0.507 (−0.590 to −0.429) | 0 / 61 | <0.001 |

**Verdict: not supported.** The fine-tuned model scored lower than every comparison arm, and
every difference CI is below zero.

Secondary (pre-registered, labeled secondary):

| Split | n | FT F1 | vs base on | vs base off | vs rule-based |
|---|---|---|---|---|---|
| Reconstructed (real confirmed repairs) | 62 | 0.000 | 0.214 (diff CI −0.281 to −0.088) | 0.232 (−0.303 to −0.114) | 0.602 (−0.664 to −0.481) |
| Synthetic (invented live data) | 40 | 0.409 | 0.467 (−0.134 to +0.015) | 0.469 (−0.177 to +0.045) | 0.748 (−0.416 to −0.224) |
| Platform seen in training | 55 | 0.211 | 0.374 (−0.232 to −0.047) | 0.323 (−0.209 to −0.016) | 0.651 (−0.532 to −0.328) |
| Platform not seen in training | 47 | 0.204 | 0.352 (−0.223 to −0.042) | 0.502 (−0.375 to −0.082) | 0.834 (−0.706 to −0.435) |

(The "vs" columns give the other arm's F1, then the CI of FT minus that arm.) On the 40
synthetic cases, which carry live data, the fine-tuned model is not distinguishable from
either base run: both CIs include zero, and McNemar is 2/2, p = 1.0 vs thinking on and 4/9,
p = 0.27 vs thinking off. All of its H1 deficit against the base model is on the 62
reconstructed cases, where it scores 0.

## H4 — documented known issue on profiles with no trouble code

> The fine-tuned model will correctly identify a documented known issue for a greater
> proportion of vehicle profiles without any active diagnostic trouble code than the
> un-tuned base model.

| Fine-tuned vs | Hit rate diff (paired bootstrap 95% CI) | FT hit, other missed / other hit, FT missed | McNemar p |
|---|---|---|---|
| Base, thinking on | +0.133 (+0.033 to +0.267) | 4 / 0 | 0.125 |
| Base, thinking off | +0.367 (+0.200 to +0.533) | 11 / 0 | 0.001 |

**Verdict: supported against the base model in both modes, with three caveats.**
- The pre-registered statistic for H4 is the bootstrap CI. It excludes zero for both base runs.
- Against base thinking-on, the exact McNemar test is not significant (p = 0.125). There are
  only 4 discordant profiles, all in the fine-tuned model's favor: every profile base
  thinking-on hit, the fine-tune also hit.
- The fine-tuned hit rate (0.40) is below the pre-registered 0.50 bar. Its CI (0.23–0.57)
  includes the part-level null of 0.333, a fixed answer that names common parts. It does beat
  the system-level null (0.0) on its CI.

## H2 — vehicle-specificity rubric

> Diagnostic outputs incorporating vehicle-specific make, model, year, and engine context
> will score higher on a vehicle-specificity rubric than code-only outputs.

Scored 2026-11-08 by `claude-opus-5` (effort medium, answers blinded, rubric
`eval/h2/rubric.md`, 0–5). 498 items, 0 failed. Raw output: `eval/h2/results.json`.

Primary (102 coded cases, mean rubric score, bootstrap 95% CI):

| Arm | Mean | Paired diff vs rule-based (code-only) |
|---|---|---|
| Rule-based (code-only) | 0.00 (0.00–0.00) | — |
| Base, thinking off | 2.75 (2.62–2.86) | +2.75 (2.62 to 2.86) |
| Base, thinking on | 3.16 (3.03–3.28) | +3.16 (3.04 to 3.28) |
| Fine-tuned | 3.24 (3.13–3.34) | +3.24 (3.13 to 3.34) |

**Verdict: supported.** Vehicle-specific output scores about 3 points higher than code-only
output, and every CI excludes zero. The code-only arm scored 0 on every item, so this
comparison is close to a floor effect: the rubric rewards naming the vehicle, which a bare
code string never does.

Secondary:

| Comparison | Mean diff (95% CI) |
|---|---|
| Fine-tuned vs base thinking on, 102 coded | +0.08 (−0.03 to +0.19), not distinguishable |
| Fine-tuned vs base thinking off, 102 coded | +0.49 (+0.36 to +0.63) |
| Fine-tuned vs base thinking on, 30 codeless | +0.97 (+0.43 to +1.50) |
| Fine-tuned vs base thinking off, 30 codeless | +1.37 (+0.90 to +1.80) |

Codeless means: fine-tuned 2.77, base on 1.80, base off 1.40. Item 3 (known issue) is set to 0
mechanically when the saved response has no retrieved `data_sources`. Blinding is imperfect:
code-only text is recognisable by its form.

## H3 — comprehension quiz

> Participants shown ClearDrive output will score significantly higher on a
> fault-comprehension quiz than participants shown raw diagnostic trouble codes alone.

The human study is IRB-approved and runs outside this repo. Quiz scores are not reported here.
This repo supplies the ClearDrive stimuli only.

Stimuli generated 2026-11-08 by `scripts/h3_generate.py`, run id `h3-ft-2026-11-08`. Model
`cleardrive-qwen-ft`, thinking off, on the 5090 at 127.0.0.1, with the same serving checks as
the eval runs. All 3 calls returned 200 with `finish_reason` stop. Scenarios were hand-chosen
from the quiz (`eval/h3/scenarios.json`): vehicle and trouble code only, with no live data.

| Case | Vehicle | Code | Answer |
|---|---|---|---|
| H3-1 | 2004 Volvo V70 2.5T | P0305 | `eval/h3/answers/h3-ft-2026-11-08/H3-1.json` |
| H3-2 | 2011 Toyota Camry 2.5L | P0420 | `eval/h3/answers/h3-ft-2026-11-08/H3-2.json` |
| H3-3 | 2013 Ford Escape 1.6L EcoBoost | none | `eval/h3/answers/h3-ft-2026-11-08/H3-3.json` |

None of these exact vehicles is in eval-v1. The models do appear in training pairs.

Known content problems in the stimuli, as generated:
- H3-1: the retrieved NHTSA recalls are not misfire-related (for example, a GPS battery).
- H3-2: `owner_reports` is unrelated to P0420 (odometer fraud, dashboard glare). `urgency`
  says coolant temperature was missing.
- H3-3: says "1.6L EcoBoost" and then "listed as naturally aspirated".

## Finding: the fine-tuned model abstains on code-only scans (analysis rule 6)

The `/interpret` prompt says LIKELY CAUSES must come from the computed differential, and must
say the evidence does not narrow the cause when that differential is empty. The 62
reconstructed cases have codes but no live data, so their differential is empty. In training,
82% of the targets wrote this abstention.

| Arm | Names a cause: reconstructed (62) | Names a cause: synthetic (40) | Top-1 right when it names one (exploratory) |
|---|---|---|---|
| Fine-tuned | 0 | 20 | 16 / 20 (80%) |
| Base, thinking on | 10 | 22 | 25 / 32 (78%) |
| Base, thinking off | 12 | 26 | 31 / 38 (82%) |
| Rule-based | 93 of 102 overall | | 77 / 93 (83%) |

The fine-tuned model followed the abstention rule on every reconstructed case. The base model
broke it on 10–12 of them, and was usually right when it did. When an arm names a cause, its
accuracy is similar across arms (78–83%, exploratory, not pre-registered). The H1 gap comes
from how often each arm answers, not from how accurate it is when it answers. Rule-based
lookup always answers. This is a property of the training targets and the prompt contract,
both fixed before v1, and it is the main thing ClearDrive-Qwen v2 changes.

## Deviations from plan (all before any official run)

1. The rule-4 sampling probe first ran on the A4500, not the 5090. `.env`, loaded with
   `override=True`, replaced the shell's `OLLAMA_HOST`. The decision-relevant half (base,
   thinking off) was re-run on the 5090 with the same result: repeat_penalty stays 1.0.
   Official runs went through `scripts/local_ollama.py`, and each run's recorded host is
   127.0.0.1.
2. Ollama crashed (0xc0000005) loading the fine-tune while the base model was resident. The
   file is valid. Each run started with no model loaded.
3. Run metadata shows `backend_tree_clean: false`. The only modified tracked file was
   `features/brief-2-weekend.md`, which the commit hook re-stages after each commit. No code
   was uncommitted.

## Limitations

- The fine-tune is served with the stock Ollama template. With thinking off, this adds
  " /no_think" to the user turn, which training did not have. The prompt body is
  byte-identical.
- `ml/data/sae_j2012.json` code definitions are model-recalled and unsourced.
- The 40 synthetic cases' live data comes from `diagnostics.py` rules. The rule-based arm
  maps code ranges to labels.
- Training inputs carry no live data. 82% of training targets abstain in LIKELY CAUSES.
- 55 of 102 eval cases share a make and model with training pairs. Exclusion was by year, make
  and model, not by platform.
- One fine-tuned run, one seed. The fine-tune's second allowed run is unused.

"""Merge the ClearDrive LoRA adapter into the base model and export a Q4_K_M GGUF.

Brief 2, Phase 4.4 (written) / Phase 6.3 (run). Reads the adapter saved by
ml/train_qlora.py; writes the bf16 merged model and the GGUF the A4500's Ollama serves.

    python ml/merge_and_export.py

GGUF fallback order if the Unsloth export fails (decisions.md 2026-09-25); the merged
safetensors in ml/out/cleardrive-qwen-merged/ are kept for both:
  1. Unsloth save_pretrained_gguf (prebuilt llama.cpp)  <- this script
  2. WSL2 Ubuntu: llama.cpp convert_hf_to_gguf.py on the merged dir, then quantize Q4_K_M
  3. `ollama create` from the merged safetensors directory
"""
from __future__ import annotations

import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
OUT = REPO / "ml/out"
ADAPTER_DIR = OUT / "cleardrive-qwen-lora"
MERGED_DIR = OUT / "cleardrive-qwen-merged"
GGUF_PATH = OUT / "cleardrive-qwen-Q4_K_M.gguf"
GGUF_WORK = OUT / "cleardrive-qwen-gguf"
MAX_SEQ_LENGTH = 5632  # keep equal to ml/train_qlora.py --max-seq-length


def find_q4_gguf(work: Path) -> Path | None:
    """Newest Q4_K_M GGUF under work or its sibling "<work>_gguf", where Unsloth writes it."""
    dirs = [d for d in (work, work.parent / f"{work.name}_gguf") if d.is_dir()]
    q4 = [p for d in dirs for p in d.rglob("*.gguf") if "q4_k_m" in p.name.lower()]
    return max(q4, key=lambda p: p.stat().st_mtime, default=None)


def main() -> int:
    import unsloth  # noqa: F401  (must import before transformers)
    import torch
    from unsloth import FastLanguageModel

    if not (ADAPTER_DIR / "adapter_config.json").exists():
        print(f"FAIL: no adapter at {ADAPTER_DIR}")
        return 1

    # Loading the adapter dir pulls the base model named in adapter_config.json. Load it
    # 4-bit, as trained; save_pretrained_merged("merged_16bit") merges into 16-bit weights.
    model, tokenizer = FastLanguageModel.from_pretrained(
        model_name=str(ADAPTER_DIR),
        max_seq_length=MAX_SEQ_LENGTH,
        load_in_4bit=True,
        dtype=torch.bfloat16,
    )

    model.save_pretrained_merged(str(MERGED_DIR), tokenizer, save_method="merged_16bit")
    print(f"merged bf16: {MERGED_DIR}")

    try:
        model.save_pretrained_gguf(str(GGUF_WORK), tokenizer, quantization_method="q4_k_m")
    except Exception as e:
        print(f"FAIL: Unsloth GGUF export: {e!r}. Merged model kept at {MERGED_DIR}; use fallback 2.")
        return 2
    q4 = find_q4_gguf(GGUF_WORK)
    if q4 is None:
        print(f"FAIL: no Q4_K_M gguf under {GGUF_WORK} or {GGUF_WORK}_gguf")
        return 1
    q4.replace(GGUF_PATH)
    print(f"gguf: {GGUF_PATH} ({GGUF_PATH.stat().st_size / 1e9:.2f} GB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

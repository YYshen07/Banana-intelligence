#!/usr/bin/env python3
"""
Banana Intelligence - MLX Translation Benchmark (Speed + KV Cache + Quality Sampling)
Run when plugged in on Apple Silicon:
    python3 scripts/bench-mlx.py
"""
import copy
import gc
import time
import mlx.core as mx
from mlx_lm import load, stream_generate
from mlx_lm.models.cache import make_prompt_cache
from mlx_lm.sample_utils import make_sampler

MODELS = [
    ("Hy-MT2-1.8B-4bit", "mlx-community/Hy-MT2-1.8B-4bit", []),
    ("TranslateGemma-4B-4bit", "mlx-community/translategemma-4b-it-4bit", ["<end_of_turn>"]),
    ("Hy-MT2-7B-4bit", "mlx-community/Hy-MT2-7B-4bit", []),
    ("TranslateGemma-12B-4bit", "mlx-community/translategemma-12b-it-4bit", ["<end_of_turn>"]),
]

TEST_CASES = [
    {
        "name": "短句划词 (英→中, ~25词)",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "src_name": "English",
        "tgt_name": "Simplified Chinese",
        "text": "Apple integrated dedicated Neural Accelerators directly into every M5 GPU core, delivering over 4x peak AI compute throughput.",
    },
    {
        "name": "技术段落 (英→中, ~110词)",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "src_name": "English",
        "tgt_name": "Simplified Chinese",
        "text": (
            "Large language model decoding is fundamentally memory-bandwidth bound on consumer hardware. "
            "During autoregressive generation, each output token requires reading the entire model weight matrix "
            "from unified memory into the GPU compute units. By combining 4-bit quantization with prefix KV caching, "
            "a local macOS translation app can eliminate redundant system prompt prefill, cut time-to-first-token "
            "to well under 100 milliseconds, and stream idiomatic translations at speeds that feel instantaneous "
            "without ever sending private user text to a remote server."
        ),
    },
    {
        "name": "口语/产品文案 (中→英)",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "src_name": "Simplified Chinese",
        "tgt_name": "English",
        "text": "按下快捷键就能在任意窗口呼出液态玻璃悬浮窗，纯本地秒级出字，隐私数据绝不离开你的 Mac。",
    },
]


def is_translategemma(repo_id: str) -> bool:
    return "translategemma" in repo_id.lower()


def build_prompt(tokenizer, repo_id: str, case: dict):
    if is_translategemma(repo_id):
        messages = [
            {
                "role": "user",
                "content": [
                    {
                        "type": "text",
                        "source_lang_code": case["src_code"],
                        "target_lang_code": case["tgt_code"],
                        "text": case["text"],
                    }
                ],
            }
        ]
        try:
            return tokenizer.apply_chat_template(
                messages, tokenize=False, add_generation_prompt=True
            )
        except Exception:
            pass

    messages = [
        {
            "role": "user",
            "content": f"Translate the following segment into {case['tgt_name']}, without additional explanation.\n\n{case['text']}",
        }
    ]
    return tokenizer.apply_chat_template(
        messages, tokenize=False, add_generation_prompt=True
    )


def run_once(model, tokenizer, prompt, max_tokens=256, prompt_cache=None):
    sampler = make_sampler(temp=0.0)
    t0 = time.perf_counter()
    first_token_time = None
    out_chunks = []
    last_resp = None

    for resp in stream_generate(
        model,
        tokenizer,
        prompt=prompt,
        max_tokens=max_tokens,
        sampler=sampler,
        prompt_cache=prompt_cache,
    ):
        if first_token_time is None:
            first_token_time = time.perf_counter()
        out_chunks.append(resp.text)
        last_resp = resp

    t_end = time.perf_counter()
    ttft_ms = ((first_token_time or t_end) - t0) * 1000.0
    total_ms = (t_end - t0) * 1000.0
    return {
        "text": "".join(out_chunks).strip(),
        "ttft_ms": ttft_ms,
        "total_ms": total_ms,
        "prompt_tokens": last_resp.prompt_tokens if last_resp else 0,
        "prompt_tps": last_resp.prompt_tps if last_resp else 0.0,
        "gen_tokens": last_resp.generation_tokens if last_resp else 0,
        "gen_tps": last_resp.generation_tps if last_resp else 0.0,
        "peak_mem_gb": (last_resp.peak_memory if last_resp else 0.0),
    }


def benchmark_model(label: str, repo_id: str, extra_eos: list[str]):
    print(f"\n{'='*72}")
    print(f"MODEL: {label} ({repo_id})")
    print(f"{'='*72}")

    mx.reset_peak_memory()
    t_load0 = time.perf_counter()
    model, tokenizer = load(repo_id)
    for tok in extra_eos:
        tokenizer.add_eos_token(tok)
    load_sec = time.perf_counter() - t_load0
    active_gb = mx.get_active_memory() / 1e9
    print(f"[Load] Time: {load_sec:.2f}s | Resident GPU Mem: {active_gb:.2f} GB")

    # Warmup Metal kernels
    warm_prompt = build_prompt(tokenizer, repo_id, TEST_CASES[0])
    _ = run_once(model, tokenizer, warm_prompt, max_tokens=8)
    mx.reset_peak_memory()

    print("\n--- 1. 标准模式（无 Prefix KV Cache）---")
    for case in TEST_CASES:
        prompt = build_prompt(tokenizer, repo_id, case)
        res = run_once(model, tokenizer, prompt, max_tokens=256)
        print(
            f"  [{case['name']}] TTFT: {res['ttft_ms']:.1f} ms | "
            f"Total: {res['total_ms']:.0f} ms | "
            f"Prefill: {res['prompt_tps']:.0f} tok/s ({res['prompt_tokens']}t) | "
            f"Decode: {res['gen_tps']:.1f} tok/s ({res['gen_tokens']}t) | "
            f"PeakMem: {res['peak_mem_gb']:.2f} GB"
        )
        print(f"    译文: {res['text']}")

    del model, tokenizer
    gc.collect()
    mx.clear_cache()


if __name__ == "__main__":
    print(f"MLX Device: {mx.default_device()}")
    for label, repo_id, extra_eos in MODELS:
        benchmark_model(label, repo_id, extra_eos)

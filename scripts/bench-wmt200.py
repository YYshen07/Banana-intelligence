#!/usr/bin/env python3
"""
Banana Intelligence - Official WMT24++ 200-Case Benchmark (100 En->Zh + 100 Zh->En)
Evaluates all 4 downloaded 4-bit MLX models on speed, memory, chrF++, and BLEU.
Saves results to docs/bench-wmt200-results.json.
"""
import gc
import json
import statistics
import time
from pathlib import Path

import mlx.core as mx
import sacrebleu
from mlx_lm import load, stream_generate
from mlx_lm.sample_utils import make_sampler

MODELS = [
    ("Hy-MT2-1.8B-4bit", "mlx-community/Hy-MT2-1.8B-4bit", []),
    ("TranslateGemma-4B-4bit", "mlx-community/translategemma-4b-it-4bit", ["<end_of_turn>"]),
    ("Hy-MT2-7B-4bit", "mlx-community/Hy-MT2-7B-4bit", []),
    ("TranslateGemma-12B-4bit", "mlx-community/translategemma-12b-it-4bit", ["<end_of_turn>"]),
]

DATASET_PATH = Path(__file__).resolve().parent / "wmt24pp_200.json"
OUT_PATH = Path(__file__).resolve().parent.parent / "docs" / "bench-wmt200-results.json"


def is_translategemma(repo_id: str) -> bool:
    return "translategemma" in repo_id.lower()


def build_prompt(tokenizer, repo_id: str, case: dict) -> str:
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


def run_once(model, tokenizer, prompt: str, extra_eos: list[str], max_tokens: int = 320):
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
    ):
        if first_token_time is None:
            first_token_time = time.perf_counter()
        if any(tok in resp.text for tok in extra_eos):
            break
        out_chunks.append(resp.text)
        last_resp = resp

    t_end = time.perf_counter()
    raw_text = "".join(out_chunks)
    for tok in extra_eos:
        raw_text = raw_text.replace(tok, "")
    return {
        "text": raw_text.strip(),
        "ttft_ms": ((first_token_time or t_end) - t0) * 1000.0,
        "total_ms": (t_end - t0) * 1000.0,
        "prompt_tokens": last_resp.prompt_tokens if last_resp else 0,
        "gen_tokens": last_resp.generation_tokens if last_resp else 0,
        "gen_tps": last_resp.generation_tps if last_resp else 0.0,
        "peak_mem_gb": last_resp.peak_memory if last_resp else 0.0,
    }


def evaluate_model(label: str, repo_id: str, extra_eos: list[str], cases: list[dict]) -> dict:
    print(f"\n{'='*76}\nWMT24++ 200-Case Benchmark: {label} ({repo_id})\n{'='*76}", flush=True)
    mx.reset_peak_memory()
    t0 = time.perf_counter()
    model, tokenizer = load(repo_id)
    for tok in extra_eos:
        tokenizer.add_eos_token(tok)
    load_sec = time.perf_counter() - t0
    resident_gb = mx.get_active_memory() / 1e9

    # Warmup
    _ = run_once(model, tokenizer, build_prompt(tokenizer, repo_id, cases[0]), extra_eos, max_tokens=16)
    mx.reset_peak_memory()

    results = []
    t_all = time.perf_counter()
    for idx, case in enumerate(cases, 1):
        prompt = build_prompt(tokenizer, repo_id, case)
        res = run_once(model, tokenizer, prompt, extra_eos, max_tokens=320)
        results.append({
            "id": case["id"],
            "domain": case["domain"],
            "direction": f"{case['src_code']}->{case['tgt_code']}",
            "source": case["text"],
            "ref": case["ref"],
            "hyp": res["text"],
            "ttft_ms": round(res["ttft_ms"], 1),
            "total_ms": round(res["total_ms"], 0),
            "gen_tokens": res["gen_tokens"],
            "gen_tps": round(res["gen_tps"], 1),
            "peak_mem_gb": round(res["peak_mem_gb"], 2),
        })
        if idx % 25 == 0 or idx == len(cases):
            elapsed = time.perf_counter() - t_all
            print(f"  Progress: {idx}/{len(cases)} ({elapsed:.1f}s elapsed)", flush=True)

    en2zh_hyps = [r["hyp"] for r in results if r["direction"] == "en->zh-Hans"]
    en2zh_refs = [r["ref"] for r in results if r["direction"] == "en->zh-Hans"]
    zh2en_hyps = [r["hyp"] for r in results if r["direction"] == "zh-Hans->en"]
    zh2en_refs = [r["ref"] for r in results if r["direction"] == "zh-Hans->en"]

    chrf_en2zh = sacrebleu.corpus_chrf(en2zh_hyps, [en2zh_refs], word_order=2).score
    bleu_en2zh = sacrebleu.corpus_bleu(en2zh_hyps, [en2zh_refs], tokenize="zh").score
    chrf_zh2en = sacrebleu.corpus_chrf(zh2en_hyps, [zh2en_refs], word_order=2).score
    bleu_zh2en = sacrebleu.corpus_bleu(zh2en_hyps, [zh2en_refs], tokenize="13a").score

    # Domain breakdown
    news_h_ez = [r["hyp"] for r in results if r["direction"] == "en->zh-Hans" and r["domain"] == "news"]
    news_r_ez = [r["ref"] for r in results if r["direction"] == "en->zh-Hans" and r["domain"] == "news"]
    soc_h_ez = [r["hyp"] for r in results if r["direction"] == "en->zh-Hans" and r["domain"] == "social"]
    soc_r_ez = [r["ref"] for r in results if r["direction"] == "en->zh-Hans" and r["domain"] == "social"]

    ttfts = [r["ttft_ms"] for r in results]
    totals = [r["total_ms"] for r in results]
    gen_tps = [r["gen_tps"] for r in results if r["gen_tps"] > 0]
    peak_mem = max(r["peak_mem_gb"] for r in results)

    summary = {
        "label": label,
        "repo_id": repo_id,
        "num_cases": len(results),
        "load_sec": round(load_sec, 2),
        "resident_gb": round(resident_gb, 2),
        "peak_gb": round(peak_mem, 2),
        "ttft_median_ms": round(statistics.median(ttfts), 1),
        "ttft_p95_ms": round(sorted(ttfts)[int(len(ttfts) * 0.95) - 1], 1),
        "total_median_ms": round(statistics.median(totals), 0),
        "decode_tps_mean": round(statistics.mean(gen_tps), 1),
        "chrf_en2zh": round(chrf_en2zh, 2),
        "bleu_en2zh": round(bleu_en2zh, 2),
        "chrf_zh2en": round(chrf_zh2en, 2),
        "bleu_zh2en": round(bleu_zh2en, 2),
        "chrf_avg": round((chrf_en2zh + chrf_zh2en) / 2.0, 2),
        "bleu_avg": round((bleu_en2zh + bleu_zh2en) / 2.0, 2),
        "chrf_en2zh_news": round(sacrebleu.corpus_chrf(news_h_ez, [news_r_ez], word_order=2).score, 2) if news_h_ez else None,
        "chrf_en2zh_social": round(sacrebleu.corpus_chrf(soc_h_ez, [soc_r_ez], word_order=2).score, 2) if soc_h_ez else None,
    }

    print(
        f"\n>>> WMT24++ SUMMARY [{label}]: Load={summary['load_sec']}s | Mem={summary['resident_gb']}/{summary['peak_gb']}GB | "
        f"TTFT(med/p95)={summary['ttft_median_ms']}/{summary['ttft_p95_ms']}ms | Decode={summary['decode_tps_mean']} tok/s | "
        f"chrF++={summary['chrf_avg']} (En->Zh {summary['chrf_en2zh']}, Zh->En {summary['chrf_zh2en']}) | "
        f"BLEU={summary['bleu_avg']} (En->Zh {summary['bleu_en2zh']}, Zh->En {summary['bleu_zh2en']})",
        flush=True,
    )

    del model, tokenizer
    gc.collect()
    mx.clear_cache()

    return {"summary": summary, "cases": results}


def main():
    cases = json.loads(DATASET_PATH.read_text(encoding="utf-8"))
    all_results = {
        "dataset": "google/wmt24pp (en-zh_CN, 100 En->Zh + 100 Zh->En)",
        "device": str(mx.default_device()),
        "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
        "models": [],
    }
    for label, repo_id, extra_eos in MODELS:
        all_results["models"].append(evaluate_model(label, repo_id, extra_eos, cases))
        # Save incrementally after each model finishes
        OUT_PATH.write_text(json.dumps(all_results, ensure_ascii=False, indent=2), encoding="utf-8")

    print(f"\nSaved full WMT24++ 200-case results to {OUT_PATH}", flush=True)


if __name__ == "__main__":
    main()

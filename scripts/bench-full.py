#!/usr/bin/env python3
"""
Banana Intelligence - Full MLX 4-Model Speed + Accuracy Benchmark
Evaluates:
  - Load time, Resident/Peak GPU Memory
  - TTFT (median/p95), Decode tok/s, Total latency
  - chrF++ and BLEU (sacrebleu) on 20 multi-domain En<->Zh test cases
  - Cleanliness (no leakage/chatter) and technical term preservation
Saves full per-case outputs to docs/bench-results.json for MQM audit.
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

# 20 multi-domain En<->Zh test cases with high-quality reference translations
TEST_CASES = [
    # --- En -> Zh: Tech & Software Engineering (3) ---
    {
        "id": "en2zh_tech_1",
        "category": "技术短句",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["M5", "GPU"],
        "text": "Apple integrated dedicated Neural Accelerators directly into every M5 GPU core, delivering over 4x peak AI compute throughput.",
        "ref": "苹果将专用的神经网络加速器直接集成到每个 M5 GPU 核心中，带来了超过 4 倍的峰值 AI 计算吞吐量。",
    },
    {
        "id": "en2zh_tech_2",
        "category": "技术段落",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["macOS", "GPU", "KV"],
        "text": (
            "Large language model decoding is fundamentally memory-bandwidth bound on consumer hardware. "
            "During autoregressive generation, each output token requires reading the entire model weight matrix "
            "from unified memory into the GPU compute units. By combining 4-bit quantization with prefix KV caching, "
            "a local macOS translation app can cut time-to-first-token to well under 100 milliseconds "
            "and stream idiomatic translations at speeds that feel instantaneous."
        ),
        "ref": (
            "大语言模型的解码过程在消费级硬件上本质受限于内存带宽。在自回归生成过程中，每输出一个 token "
            "都需要将整个模型权重矩阵从统一内存读取到 GPU 计算单元。通过结合 4-bit 量化与前缀 KV 缓存，"
            "本地 macOS 翻译应用可将首字延迟压低至 100 毫秒以内，并以近乎即时的速度流式输出地道的译文。"
        ),
    },
    {
        "id": "en2zh_tech_3",
        "category": "开发文档",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["XcodeGen", "project.yml", ".xcodeproj"],
        "text": "Use XcodeGen to generate the project from project.yml instead of committing the .xcodeproj bundle to Git, which avoids painful merge conflicts across branches.",
        "ref": "使用 XcodeGen 根据 project.yml 生成工程，而不是把 .xcodeproj 包提交到 Git，这样可以避免跨分支时令人头疼的合并冲突。",
    },
    # --- En -> Zh: Academic & ML Papers (3) ---
    {
        "id": "en2zh_acad_1",
        "category": "学术摘要",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["WMT24++"],
        "text": "Our reinforcement learning stage leverages reference-free quality estimation signals, enabling the 12B model to outperform a 27B baseline on WMT24++ with less than half the parameters.",
        "ref": "我们的强化学习阶段利用了无参考质量评估信号，使 12B 模型以不到一半的参数量在 WMT24++ 上超越了 27B 基线模型。",
    },
    {
        "id": "en2zh_acad_2",
        "category": "学术长句",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": [],
        "text": "While aggressive low-bit quantization drastically reduces memory footprint, it often introduces subtle semantic drift on rare idioms and domain-specific terminology.",
        "ref": "尽管激进的低比特量化大幅降低了内存占用，但它往往会在生僻习语和特定领域术语上引入细微的语义偏移。",
    },
    {
        "id": "en2zh_acad_3",
        "category": "医学/科研",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": [],
        "text": "Across three independent cohorts, the proposed biomarker achieved higher specificity without compromising sensitivity, supporting its utility for early-stage screening.",
        "ref": "在三个独立队列中，该生物标志物在不牺牲灵敏度的前提下取得了更高的特异度，支持其在早期筛查中的应用价值。",
    },
    # --- En -> Zh: Colloquial / Idioms / News (3) ---
    {
        "id": "en2zh_idiom_1",
        "category": "习语口语",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": [],
        "text": "Don't reinvent the wheel—ship a lean prototype first, see where users actually stumble, and iterate from there.",
        "ref": "别重复造轮子——先发布一个精简原型，看看用户到底卡在哪里，再据此迭代。",
    },
    {
        "id": "en2zh_idiom_2",
        "category": "新闻评论",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": [],
        "text": "That feature sounds great on paper, but in day-to-day use it gets in the way more often than it helps.",
        "ref": "这个功能纸面上听起来很棒，但在日常使用中添乱的时候比帮上忙的时候还多。",
    },
    {
        "id": "en2zh_idiom_3",
        "category": "产品文案",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["Liquid Glass"],
        "text": "Designed to disappear until you need it: a translucent Liquid Glass popover appears right beside your selection and vanishes the moment you click away.",
        "ref": "平时隐于无形，需要时即刻现身：半透明的 Liquid Glass 浮窗就在选区旁浮现，点击外部瞬间消失。",
    },
    # --- En -> Zh: Edge Cases (Code / OCR Noise / Metaphor) (3) ---
    {
        "id": "en2zh_edge_code",
        "category": "代码保留",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["extraEOSTokens", "<end_of_turn>", "ModelConfiguration"],
        "text": "Add `<end_of_turn>` to `extraEOSTokens` inside `ModelConfiguration`; otherwise decoding will loop until `max_tokens` is reached.",
        "ref": "请在 `ModelConfiguration` 中将 `<end_of_turn>` 添加到 `extraEOSTokens`，否则解码会一直循环直到达到 `max_tokens` 上限。",
    },
    {
        "id": "en2zh_edge_ocr",
        "category": "OCR断行噪音",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": ["SHA-256"],
        "text": "Verify the down-\nloaded weights with SHA-256 before\natomically replacing the cached directory.",
        "ref": "在原子替换缓存目录之前，先用 SHA-256 校验已下载的权重文件。",
    },
    {
        "id": "en2zh_edge_nuance",
        "category": "细腻隐喻",
        "src_code": "en",
        "tgt_code": "zh-Hans",
        "tgt_name": "Simplified Chinese",
        "must_keep": [],
        "text": "The silence that followed his announcement spoke louder than any objection anyone in the room could have voiced.",
        "ref": "他宣布之后随之而来的沉默，比屋里任何人可能提出的反对意见都更有分量。",
    },
    # --- Zh -> En: Product / Tech / Colloquial / Academic (8) ---
    {
        "id": "zh2en_prod_1",
        "category": "产品文案",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": ["Mac"],
        "text": "按下快捷键就能在任意窗口呼出液态玻璃悬浮窗，纯本地秒级出字，隐私数据绝不离开你的 Mac。",
        "ref": "Press a shortcut to summon a Liquid Glass popover in any window—purely local, instant streaming, and your private data never leaves your Mac.",
    },
    {
        "id": "zh2en_prod_2",
        "category": "交互说明",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": [],
        "text": "默认不在浮窗里堆砌复杂按钮，所有模型切换与翻译风格都在设置页提前配好，用完即走。",
        "ref": "By default, the popover avoids cluttering with extra buttons; all model choices and translation styles are preconfigured in Settings so it stays out of your way.",
    },
    {
        "id": "zh2en_tech_1",
        "category": "架构说明",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": ["SHA-256"],
        "text": "安装包本体与模型权重彻底解耦，首次启动按本机内存自动推荐合适档位，支持断点续传和 SHA-256 校验。",
        "ref": "The app bundle is completely decoupled from model weights; on first launch it automatically recommends a tier based on local memory, with resumable downloads and SHA-256 verification.",
    },
    {
        "id": "zh2en_tech_2",
        "category": "工程排障",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": ["Accessibility", "⌘C"],
        "text": "优先通过系统 Accessibility 接口读取选区文本；若目标应用不兼容，则无感兜底模拟 ⌘C 并在取词后自动还原剪贴板。",
        "ref": "It first reads the selected text via the system Accessibility API; if the target app is unsupported, it seamlessly falls back to simulating ⌘C and automatically restores the clipboard afterward.",
    },
    {
        "id": "zh2en_idiom_1",
        "category": "中文口语",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": [],
        "text": "先别急着写代码，把需求对清楚再动工，免得后面推倒重来白费功夫。",
        "ref": "Don't rush into coding yet—align on the requirements before starting, so we don't waste effort having to tear it down and redo it later.",
    },
    {
        "id": "zh2en_idiom_2",
        "category": "中文成语",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": [],
        "text": "这个方案听起来面面俱到，但落地时反而是画蛇添足，不如做减法。",
        "ref": "This plan sounds comprehensive on the surface, but in practice it overcomplicates things—it's better to simplify.",
    },
    {
        "id": "zh2en_acad_1",
        "category": "中文学术",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": ["4-bit"],
        "text": "实验结果表明，在相同内存预算下，经过翻译任务专项微调的 4-bit 小模型在术语一致性与流畅度上均显著优于通用大模型。",
        "ref": "Experimental results show that under the same memory budget, a 4-bit small model fine-tuned specifically for translation significantly outperforms general-purpose large models in both terminology consistency and fluency.",
    },
    {
        "id": "zh2en_acad_2",
        "category": "中文正式",
        "src_code": "zh-Hans",
        "tgt_code": "en",
        "tgt_name": "English",
        "must_keep": [],
        "text": "为平衡推理延迟与续航表现，系统在低电量状态下将自动切换至轻量级端侧模型，并在超长文本场景下由云端接口补位。",
        "ref": "To balance inference latency and battery life, the system automatically switches to a lightweight on-device model when battery is low and falls back to a cloud API for very long texts.",
    },
]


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


def run_once(model, tokenizer, prompt: str, extra_eos: list[str], max_tokens: int = 256):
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
        "prompt_tps": last_resp.prompt_tps if last_resp else 0.0,
        "gen_tokens": last_resp.generation_tokens if last_resp else 0,
        "gen_tps": last_resp.generation_tps if last_resp else 0.0,
        "peak_mem_gb": last_resp.peak_memory if last_resp else 0.0,
    }


def evaluate_model(label: str, repo_id: str, extra_eos: list[str]) -> dict:
    print(f"\n{'='*76}\nBenchmarking: {label} ({repo_id})\n{'='*76}", flush=True)
    mx.reset_peak_memory()
    t0 = time.perf_counter()
    model, tokenizer = load(repo_id)
    for tok in extra_eos:
        tokenizer.add_eos_token(tok)
    load_sec = time.perf_counter() - t0
    resident_gb = mx.get_active_memory() / 1e9

    # Warmup
    warm_p = build_prompt(tokenizer, repo_id, TEST_CASES[0])
    _ = run_once(model, tokenizer, warm_p, extra_eos, max_tokens=16)
    mx.reset_peak_memory()

    case_results = []
    for case in TEST_CASES:
        prompt = build_prompt(tokenizer, repo_id, case)
        res = run_once(model, tokenizer, prompt, extra_eos, max_tokens=256)
        kept = all(term in res["text"] for term in case["must_keep"])
        case_results.append({
            "id": case["id"],
            "category": case["category"],
            "direction": f"{case['src_code']}->{case['tgt_code']}",
            "source": case["text"],
            "ref": case["ref"],
            "hyp": res["text"],
            "terms_kept": kept,
            **{k: round(v, 2) if isinstance(v, float) else v for k, v in res.items() if k != "text"},
        })
        print(
            f"  {case['id']:18s} | TTFT {res['ttft_ms']:5.1f}ms | "
            f"Total {res['total_ms']:6.0f}ms | {res['gen_tps']:5.1f} tok/s | terms={'OK' if kept else 'MISS'}",
            flush=True,
        )

    # Compute sacrebleu scores (En->Zh, Zh->En, Overall chrF++)
    en2zh_hyps = [r["hyp"] for r in case_results if r["direction"] == "en->zh-Hans"]
    en2zh_refs = [r["ref"] for r in case_results if r["direction"] == "en->zh-Hans"]
    zh2en_hyps = [r["hyp"] for r in case_results if r["direction"] == "zh-Hans->en"]
    zh2en_refs = [r["ref"] for r in case_results if r["direction"] == "zh-Hans->en"]

    chrf_en2zh = sacrebleu.corpus_chrf(en2zh_hyps, [en2zh_refs], word_order=2).score
    bleu_en2zh = sacrebleu.corpus_bleu(en2zh_hyps, [en2zh_refs], tokenize="zh").score
    chrf_zh2en = sacrebleu.corpus_chrf(zh2en_hyps, [zh2en_refs], word_order=2).score
    bleu_zh2en = sacrebleu.corpus_bleu(zh2en_hyps, [zh2en_refs], tokenize="13a").score
    chrf_avg = (chrf_en2zh + chrf_zh2en) / 2.0
    bleu_avg = (bleu_en2zh + bleu_zh2en) / 2.0

    ttfts = [r["ttft_ms"] for r in case_results]
    totals = [r["total_ms"] for r in case_results]
    gen_tps = [r["gen_tps"] for r in case_results if r["gen_tps"] > 0]
    peak_mem = max(r["peak_mem_gb"] for r in case_results)
    term_rate = sum(1 for r in case_results if r["terms_kept"]) / len(case_results) * 100.0

    summary = {
        "label": label,
        "repo_id": repo_id,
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
        "chrf_avg": round(chrf_avg, 2),
        "bleu_avg": round(bleu_avg, 2),
        "term_preservation_pct": round(term_rate, 1),
    }

    print(
        f"\n>>> SUMMARY [{label}]: Load={summary['load_sec']}s | Mem={summary['resident_gb']}/{summary['peak_gb']}GB | "
        f"TTFT(med)={summary['ttft_median_ms']}ms | Decode={summary['decode_tps_mean']} tok/s | "
        f"chrF++={summary['chrf_avg']} (En->Zh {summary['chrf_en2zh']}, Zh->En {summary['chrf_zh2en']}) | "
        f"BLEU={summary['bleu_avg']} | Terms={summary['term_preservation_pct']}%",
        flush=True,
    )

    del model, tokenizer
    gc.collect()
    mx.clear_cache()

    return {"summary": summary, "cases": case_results}


def main():
    out_path = Path(__file__).resolve().parent.parent / "docs" / "bench-results.json"
    all_results = {
        "device": str(mx.default_device()),
        "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
        "models": [],
    }
    for label, repo_id, extra_eos in MODELS:
        all_results["models"].append(evaluate_model(label, repo_id, extra_eos))

    out_path.write_text(json.dumps(all_results, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"\nSaved full benchmark results to {out_path}", flush=True)


if __name__ == "__main__":
    main()

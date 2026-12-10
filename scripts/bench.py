#!/usr/bin/env python3
"""Benchmark the recipe's engine with the protocol in the README.

    python scripts/bench.py                     # 3 depths, 512-token answers
    python scripts/bench.py --label DFlash2 --depths 0,60000,83000 --max-tokens 512
    python scripts/bench.py --url http://127.0.0.1:8092

Every prompt carries a random salt, so the conversation cache serves nothing and the
prefill is real. For each depth it prints the total prompt tokens (new + reused),
prefill tok/s over the new tokens, decode tok/s, draft acceptance, and the expert-cache
hit rate the engine recorded for that request.
"""
from __future__ import annotations

import argparse
import json
import random
import time
import urllib.request

PARA = (
    "A reverse proxy and an origin server can disagree about where an HTTP request ends "
    "when each applies a different framing rule to the same headers. Content-Length and "
    "Transfer-Encoding are the two framing mechanisms, and a message that carries both "
    "is ambiguous unless the receiver normalizes them the same way. A desync lets one "
    "request hide inside another, so the front end forwards something the back end reads "
    "as a second message. "
)
INSTR = ("\n\nWrite a detailed five hundred word analysis of the text above: the framing "
         "rules, how a proxy and an origin can diverge, and how to fix it.")


def payload(salt: str, target_tokens: int) -> str:
    if target_tokens <= 0:
        return "Write a detailed five hundred word analysis of HTTP request smuggling."
    # ~5.5 characters per token on this tokenizer; the engine reports the true count.
    need = int(target_tokens * 5.5)
    head = f"Document {salt} / depth {target_tokens}. "
    return (head + PARA * (need // len(PARA) + 1))[:need] + INSTR


def metrics(url: str) -> dict:
    try:
        with urllib.request.urlopen(url + "/metrics", timeout=10) as r:
            return json.load(r)
    except Exception:
        return {}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:8092")
    ap.add_argument("--label", default="arm")
    ap.add_argument("--depths", default="0,60000,83000",
                    help="prompt-token targets, comma separated; 0 = short prompt")
    ap.add_argument("--max-tokens", type=int, default=512)
    ap.add_argument("--temperature", type=float, default=0.7)
    ap.add_argument("--reasoning", default="none", help="none|low|medium|high")
    args = ap.parse_args()

    model = (metrics(args.url).get("engine") or {}).get("model") or "qwen4-35b-a3b-unsloth-ud-q4_k_m"
    salt = "run-%08x" % random.getrandbits(32)

    print(f"# {args.label}: {args.max_tokens}-token answers, temperature {args.temperature}, "
          f"reasoning {args.reasoning}, unique prompts (no cache reuse)")
    print(f"{'prompt':>8} {'prefill':>9} {'decode':>9} {'accepted':>12} {'hit':>6} {'wall':>6}")
    for target in (int(x) for x in args.depths.split(",")):
        body = json.dumps({
            "model": model,
            "messages": [{"role": "user", "content": payload(salt, target)}],
            "max_tokens": args.max_tokens,
            "temperature": args.temperature,
            "reasoning_effort": args.reasoning,
            "stream": False,
        }).encode()
        req = urllib.request.Request(args.url + "/v1/chat/completions", data=body,
                                     headers={"Content-Type": "application/json"})
        start = time.time()
        with urllib.request.urlopen(req, timeout=1800) as r:
            data = json.load(r)
        wall = time.time() - start
        t = data.get("timings", {})
        prompt_n, cache_n = t.get("prompt_n") or 0, t.get("cache_n") or 0
        drafts, accepted = t.get("draft_n") or 0, t.get("draft_n_accepted") or 0
        last = (metrics(args.url).get("requests") or [{}])[0]
        print(f"{prompt_n + cache_n:8} {t.get('prompt_per_second', 0):9.0f} "
              f"{t.get('predicted_per_second', 0):9.1f} {accepted:5}/{drafts:<6} "
              f"{100 * (last.get('hit_rate') or 0):5.0f}% {wall:5.1f}s", flush=True)


if __name__ == "__main__":
    main()

# Qwen4-35B-A3B on one 16 GB card — Strata `q4_lite` + MTP or DFlash2

A working recipe for `unsloth/Qwen4-35B-A3B-GGUF` UD-Q4_K_M on a single 16 GB NVIDIA
card: the 40-layer trunk view, the `--compat-bf16` pack, and the flags that measured
best here. Two drafters work: the shipped **MTP** layer (default, one release
archive) and the **RadixArk Qwen4 DFlash2** drafter (opt-in, runs on the 0.1.89 release
this recipe fetches, up to +15% decode at depth and ~630 MiB less VRAM in the A/B below).

Measured on an RTX 5060 Ti 16 GB / 63.7 GB RAM / Windows, CUDA 13.4, with this
recipe's benchmark: 512-token answers, non-thinking, temperature 0.7, unique prompts
so the conversation cache serves nothing.

| test | MTP (release engine 0.1.74) | DFlash2 (source 0.1.78) |
| --- | --- | --- |
| decode, short prompt | 117.7 tok/s | 117.1 tok/s |
| decode at ~62k prompt | 103.8 tok/s | **108.1 tok/s** (+4.1%) |
| decode at ~85k prompt | 99.5 tok/s | **114.2 tok/s** (+14.8%) |
| prefill | 2,615–2,693 tok/s | 3,148–3,243 tok/s |
| draft acceptance | 65–69% | 74–77% |
| drafter VRAM | 1,082 MiB | 449 MiB |
| context | 131,072 | 131,072 |

The two drafters are level on a short prompt; the deeper the context, the wider
DFlash2's lead, because its acceptance falls less as the prompt grows. For comparison,
the same weights on the older self-built engine (0.1.73, no drafter) gave 62.2 tok/s
and 20% acceptance.

## What you need

| thing | link |
| --- | --- |
| model | https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF (UD-Q4_K_M) |
| MTP sidecar | https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/blob/main/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf |
| engine | https://github.com/Niko1221/Strata/releases/tag/v0.2.37 — `strata-q4-lite-0.1.89-windows-x86_64-cuda-cuda13.tar.gz` (the tables below were measured on 0.1.74 from v0.2.26 unless they say otherwise) |
| tools | same repo, `terminal/tools/`: `qwen4_split_gguf.py`, `iq_pack.py`, `mtp_qwen4_rt.py` |
| model card notes | https://unsloth.ai/docs/models/qwen4 |
| DFlash2 drafter (opt-in) | https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2 — 790 MB safetensors + config.json |
| DFlash2 engine | engine 0.1.78 or newer: the 0.1.89 release above, or a source build with `-DSTRATA_GEOMETRY=q4_lite` (`scripts\15-build-engine-dflash2.ps1`) |

Rough disk: 35.2 GB of shards (23.7 + 11.5) + 1.9 GB MTP + 21.5 GB trunk view + 0.8 GB pack.

## Layout this recipe expects

```
qwen4-strata/
  models/qwen4-35b-a3b-UD-Q4_K_M/*.gguf      the two published shards
  models/qwen4-35b-a3b-UD-Q4_K_M/trunk40.gguf          written by the splitter
  models/qwen4-35b-a3b-UD-Q4_K_M/mtp/rt/               written by mtp_qwen4_rt.py
  packs/qwen4-35b-a3b-trunk40/                         written by iq_pack.py (with tokenizer/)
  data/expert-profile-40x256.bin                       neutral profile
  models/dflash2-qwen4/qwen4-dflash2.q4_0.pack         written by 05-fetch-dflash2.ps1
  engine/strata.exe + DLLs                             extracted release, or the source build
  engine-<version>/                                    a previous engine kept by 00-fetch.ps1 -UpdateEngine
  models/huihui-qwen4-35b-a3b-abliterated-UD-Q4_K_M/   second model (-Model huihui-abliterated)
  packs/huihui-qwen4-35b-a3b-abliterated-trunk40/      its pack
  configs/engine.json                                  this repo (MTP)
  configs/engine-dflash2.json                          this repo (DFlash2)
  scripts/bench.py                                     the measurement this README quotes
```

## Run

```powershell
# 1. fetch the release engine, the two shards and the MTP sidecar
powershell -File scripts\00-fetch.ps1

# 2. the Strata checkout: the preparation tools and the server live there, not in the release archive
git clone --depth 1 --branch v0.2.37 https://github.com/Niko1221/Strata C:\src\Strata
python -m venv .venv
.venv\Scripts\python -m pip install -r C:\src\Strata\terminal\requirements.txt

# 3. trunk view -> pack (+ tokenizer) -> profile -> MTP runtime
powershell -File scripts\10-prepare.ps1 -Strata C:\src\Strata

# 4. serve on 127.0.0.1:8092
powershell -File scripts\20-serve.ps1 -Strata C:\src\Strata
```

Optional, the DFlash2 drafter (same layout, same pack, no `--mtp`):

```powershell
# 5. pack the Qwen4 DFlash2 drafter (downloads 790 MB once)
powershell -File scripts\05-fetch-dflash2.ps1 -Strata C:\src\Strata

# 6. serve with the drafter on (262,144-token context, --kv-grow)
powershell -File scripts\20-serve.ps1 -Strata C:\src\Strata -Drafter dflash2
```

Coming from the 0.1.74 engine of an earlier version of this recipe: `scripts\00-fetch.ps1
-UpdateEngine` installs 0.1.89 and keeps the old engine as `engine-0.1.74\`; use a v0.2.37
checkout for `-Strata` (the server comes from it). The packs and the trunk view made with the
v0.2.26 tools load unchanged. `scripts\15-build-engine-dflash2.ps1` (a source build, needs the
CUDA toolkit) is no longer required.

Set `STRATA_HOME` to skip `-Strata`. The scripts use `.venv\Scripts\python.exe` when it exists
(`-Python` overrides): the tools need `numpy`, `regex` and `jinja2`, pinned in Strata's requirements. `20-serve.ps1 -Detached` waits for `/health`
(`-WaitSeconds`, default 600) and returns; `99-stop.ps1` stops it. `00-fetch.ps1` resumes
interrupted downloads, and falls back to .NET when `curl.exe` cannot verify the TLS chain
(a corporate proxy).

## Models

The scripts take `-Model`; the list lives in `scripts\models.ps1`. Each model has its own
folder under `models\` and its own pack, so several can sit side by side; the engine, the
MTP sidecar, the expert profile and the DFlash2 pack are shared.

| `-Model` | weights | launcher | served as |
| --- | --- | --- | --- |
| `unsloth` (default) | https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF (UD-Q4_K_M) | `scripts\20-serve.ps1` | `qwen4-35b-a3b-unsloth-ud-q4_k_m` |
| `huihui-abliterated` | https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/tree/main/unsloth (UD-Q4_K_M) | `scripts\start-abliterated.ps1` | `huihui-qwen4-35b-a3b-abliterated-ud-q4_k_m` |

The abliterated build has the same two-shard layout and sizes as unsloth's (23.7 + 11.5 GB),
so it goes through the same steps:

```powershell
powershell -File scripts\00-fetch.ps1 -Model huihui-abliterated
powershell -File scripts\10-prepare.ps1 -Strata C:\src\Strata -Model huihui-abliterated
powershell -File scripts\start-abliterated.ps1 -Strata C:\src\Strata -Detached
```

`start-abliterated.ps1` is `20-serve.ps1 -Model huihui-abliterated`: it takes the same
`-Config`, `-Drafter`, `-Detached`, `-Port` and `-Python`, and `-Prepare` runs the two steps
above first. One engine runs at a time (same port, same GPU): `99-stop.ps1`, then the other
launcher. Both drafters are the base model's.

`scripts/bench.py` on an RTX 5080 Laptop 16 GB / 63.4 GB RAM (512-token answers, temperature
0.7, one run per row; decode tok/s, then accepted drafts):

| prompt tokens | abliterated, MTP, 0.1.74, 131K | abliterated, DFlash2, 0.1.89, 256K | base model, DFlash2, 0.1.89, 256K |
| --- | --- | --- | --- |
| 35 | 81.5 · 264/361 (73.1%) | 82.7 · 199/267 (74.5%) | 87.9 · 191/253 (75.5%) |
| ~61.7k | 70.2 · 207/308 (67.2%) | 82.3 · 205/273 (75.1%) | 83.0 · 193/261 (73.9%) |
| ~85.3k | 72.6 · 225/326 (69.0%) | 86.1 · 227/276 (82.2%) | 80.8 · 200/247 (81.0%) |
| prefill at depth | 1,843-1,909 tok/s | 2,264-2,287 tok/s | 2,289-2,310 tok/s |
| VRAM at load | 13.9 GB | 12.7 GB | 12.7 GB |

Acceptance on the abliterated weights matches the base model's with either drafter, so the
base model's drafters carry over. The MTP column and the DFlash2 columns differ in engine,
drafter and context at once, so they are not an A/B of any one of them.

## 256K context

`--max-context 262144 --kv-grow`: the K/V takes VRAM only for the cells the requests reach, and
the expert cache gives slots back as the context grows. `configs/engine-dflash2.json` (the
DFlash2 arm) runs this way by default; `configs/engine-256k.json` is the MTP arm with the same
two flags.

```powershell
powershell -File scripts\20-serve.ps1 -Strata C:\src\Strata -Drafter dflash2 -Detached           # DFlash2, 256K
powershell -File scripts\20-serve.ps1 -Strata C:\src\Strata -Config engine-256k.json -Detached   # MTP, 256K
```

All three configs carry the engine `env` block, `repeat_stop_tokens`, `fit_max_tokens` and the
`allowed_hosts` entries (`host.docker.internal`, with and without the 8092 / 8094 port) of the
configs in OffensiveLab's `artex-llm` / `asteroid-llm`, whose default arm is this DFlash2
256K one.

Measured on an RTX 5080 Laptop 16 GB / 63.4 GB RAM (one run each): a 249,620-token prompt with
three facts hidden at 3%, 50% and 97%, answered 3/3 both times.

| arm | prefill | decode | VRAM at load |
| --- | --- | --- | --- |
| MTP, engine 0.1.74 | 1,709 tok/s | 92.3 tok/s | 14.1 GB |
| DFlash2, engine 0.1.89 | 2,031 tok/s | 110.1 tok/s | 12.7 GB |

## The flags that matter

```
--pack            packs/qwen4-35b-a3b-trunk40
--native          models/.../trunk40.gguf
--native-dense-gguf models/.../trunk40.gguf    # else the --ple-gguf shard joins the dense list and duplicates are refused
--ple-gguf        models/.../Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf   # the engram, shard 2
--expert-profile  data/expert-profile-40x256.bin
--expert-cache 3500 --expert-cache-per-layer
--prefill 16384
--kv k8v4 --kv-resident 20480
--mtp models/.../mtp/rt --spec 4 --spec-min-p 0.5
--max-context 131072 --vram-reserve-mib 512
```

Sampling for the non-thinking mode this arm runs in (the model card's row):
temperature 0.7, top_p 0.80, top_k 20, min_p 0, presence_penalty 1.5.

## DFlash2 drafter (opt-in, faster)

`RadixArk/Qwen4-35B-A3B-Dflash2` is a 395 M-parameter draft model trained for this
base. It runs with the same weights, pack and context as the MTP arm; only the
drafter changes, and `--mtp` is removed (one drafter per run).

Same benchmark as the table at the top (512-token answers, unique prompts, temperature
0.7), MTP and DFlash2 on the same machine:

| prompt tokens | MTP decode | DFlash2 decode | MTP accepted | DFlash2 accepted |
| --- | --- | --- | --- | --- |
| 35 | 117.7 tok/s | 117.1 tok/s | 248/359 (69.1%) | 199/270 (73.7%) |
| 61,657 | 103.8 tok/s | **108.1 tok/s** | 217/322 (67.4%) | 191/255 (74.9%) |
| 85,267 | 99.5 tok/s | **114.2 tok/s** | 228/350 (65.1%) | 204/264 (77.3%) |

At 85k prompt tokens that is 31.6 s against 37.8 s for the same 512-token answer, and
the drafter uses 449 MiB instead of 1,082 MiB, which the expert cache gets back.
Level at short prompts, +4% at ~62k, +15% at ~85k: acceptance is what changes with
depth (DFlash2 74–77%, MTP 65–69%).

Requirements, in order:

1. **Engine 0.1.78 or newer.** The 0.1.89 release that `00-fetch.ps1` installs runs it
   (checked here: it loads the pack and drafts at 74-82% acceptance); what follows is why the
   older release could not, and how to build from source instead. The 0.1.74 release checks every DFlash2 pack against the
   Flash-Next draft geometry (hidden 2560, 32 heads, kv 8) and refuses this one
   (`dflash2: the pack's shape is not the Flash-Next drafter this engine was written
   for`). Current source reads the geometry from the pack and accepts 2048/6144/16/2,
   taps 19/23/27/31/35. `scripts\15-build-engine-dflash2.ps1` builds it with
   `-DSTRATA_GEOMETRY=q4_lite -DSTRATA_NATIVE_EXPERTS=ON -DSTRATA_NO_KV_FP8=ON`
   and installs it as `engine\strata.exe` (the old binary is kept beside it).
2. **The pack**, from the checkpoint with Strata's own packer:
   `python <Strata>\terminal\tools\dflash2_pack.py model.safetensors config.json
   qwen4-dflash2.q4_0.pack --q4_0 --q4_0-selector` → 222.7 MB. The script does this.
3. **A config that names the pack.** `configs/engine-dflash2.json` has
   `"drafting": "dflash2"` and `"dflash2": {"pack": …, "family": "qwen4",
   "tap": "block-input"}`. Naming the pack bypasses the Qwen3.8-only family gate; the
   serve layer then emits `--draft dflash2 --draft-model … --draft-fallback none
   --draft-tap block-input`.

**Does it change answers?** Not by design: the target picks every token and a draft is
kept only when it equals that pick — the drafter decides how many tokens a step
yields, not the distribution. On a 16 GiB card bit-identical greedy text cannot be
demonstrated: `ADAPT_FETCH` (adaptive expert residency, on for ≤16 GiB) is not
bit-exact, and three identical greedy requests already differ **on the MTP arm**
(786/803/817 chars). That is the offload, not the drafter. For a drafter comparison
use `--spec-follow` (fixed continuation) instead of text equality.

## Measuring

`scripts/bench.py` is the measurement this README quotes. Run it with the engine idle
(no agent, no other client), one engine on the GPU:

```powershell
python scripts\bench.py --label DFlash2                    # 3 depths, 512-token answers
python scripts\bench.py --depths 0,43000 --max-tokens 300  # match an agent's shape
```

The protocol matters more than the tool:

- **512-token answers** (or the length you actually use). Acceptance and decode settle
  after the first windows; a 60-token reply is mostly start-up.
- **Non-thinking** (`reasoning_effort: none`) and the recipe's sampling row
  (temperature 0.7) — thinking changes the token mix, not the engine.
- **A unique prompt per run** (the script salts the text). Otherwise the conversation
  cache serves the prefix and `prefill` reads tens of tok/s, which is a cache hit, not
  prefill.
- **The engine idle.** A running agent shares the expert cache and the GPU: its requests
  and yours interleave.
- **Report the total prompt** (`prompt_n + cache_n`), the acceptance (`draft_n_accepted /
  draft_n`) and the expert-cache hit rate, not just tok/s. Two runs at the same depth can
  differ by 15% with none of these changing.

### What the same engine measures under different conditions

RTX 5060 Ti 16 GB, DFlash2 arm, ~43k prompt tokens:

| condition | decode | expert hit | acceptance |
| --- | --- | --- | --- |
| cold prompt, 300-token answer | 111–119 tok/s | 93–97% | 72–83% |
| the same prompt again (100% cache reuse) | 109 tok/s | 94% | 72% |
| five-turn conversation, 43k, 256-token answers | 98–113 tok/s | 93–97% | 58–76% |
| 43k, answers of 96 / 128 / 300 / 512 tokens | 112 / 135 / 151 / 130 tok/s | — | 72–83% |
| cold prompt at 59k, 512-token answer | 102–109 tok/s | 92–94% | 69–72% |

A live agent run on this engine (task text, tool JSON, 41–45k prompts, 96–342-token
continuations, 97–100% prefix reuse) measured **115, 141, 165, 172, 178, 179, 196
tok/s, median 172**, at 86–90% expert hit and 76–88% acceptance.

### The same thing from an agent's call log

An agent runtime logging every call gives a bigger sample than seven requests:
1,600+ calls on this engine in a day, split by role. Each call is a real agent turn at
48–52k prompt tokens, 76–88% draft acceptance.

| role | calls | median decode | max | avg prompt |
| --- | --- | --- | --- | --- |
| worker (tool loops) | 1,023 | 143.6 tok/s | 229.5 | 51,910 |
| planner (plans + tool calls) | 559 | 139.0 tok/s | 238.9 | 48,151 |
| main agent (chat) | 8 | 116.7 tok/s | 140.3 | 26,102 |
| goals / compactor | 10 | 122–131 tok/s | 146.0 | 1.6–4.7k |

Across all 2,547 calls recorded in a day: **p10 119.5, median 144.7, p90 184.2,
max 238.9 tok/s**.

That median sits inside the benchmark range for the same shape (118–151 at 43k), so the
two agree once the conditions are matched. The "much faster than the benchmark"
impression comes from the peaks: a single agent turn can report 196–239 tok/s when the
draft window accepts 8/8 several times in a row, while a benchmark is a median at a
fixed depth. Use the distribution, not one number.

### Why the live number is higher than the benchmark

Not a different engine and not the drafter (DFlash2, `spec 8`, in every case):

1. **Acceptance.** `tok/s ≈ accepted tokens per window × windows/s`. Agent text (tool
   calls, structured reasoning) accepts 76–88% where benchmark prose accepts 70–78%;
   at ~7 tokens/step against ~6, that is 15–20%.
2. **Depth.** The live run sits at ~43k, not the 62k/85k rows: 118 vs 108 tok/s in the
   probes above.
3. **Shape.** Each live request is a short continuation (96–342 tokens) on a parked
   conversation, so it never pays the cold 512-token tail; wall time per call is 1.3–1.7 s.
4. **Noise.** Identical probes ranged 112 → 151 tok/s with no configuration change. A
   single UI badge is a peak; a benchmark is a median.

The fair comparison is the same shape: at 43k with 300-token answers this machine
measures 118–151 tok/s, so the live median of 172 is 15–30% above it, not 2×.

## Gotchas worth knowing

- **The published GGUF is 41 blocks** (40 trunk + an in-file MTP block) with llama.cpp's
  merged tensors (`attn_qkv_gate`, `ssm_beta_alpha`, `hc_*_down_inject`). The splitter cuts
  the trunk and splits them; the engine will not read the file otherwise.
- **IQ2 quants do not run**: the engine has no GPU expert kernels for IQ2_XS/IQ2_S at
  `n_embd 2048, n_ff 512`. Q4_K_M (and IQ3_S per community reports) do.
- **No expert profile, no model**: a 40×256 profile is required or the engine segfaults on
  the first request. Upstream `make_profile.py` hard-codes 48×512, so write the neutral one.
- **The drafter costs ~1.9 GB of VRAM**, which comes out of the expert cache (hit rate
  drops ~93% → ~90%). That is the trade for the ~64% decode gain.
- **Depth is nearly free** with `k8v4` + `--kv-resident`: 102 → 97 tok/s between 512 and
  83k prompt tokens.
- **The 0.1.74 release cannot run the Qwen4 DFlash2 pack.** Its geometry check is
  Flash-Next-only; the 0.1.89 release (`00-fetch.ps1 -UpdateEngine`) or a source build can.
  The tap support (`--draft-tap block-input`) is in both, so no patches are needed.
- **`ADAPT_FETCH` makes text run-to-run non-deterministic on ≤16 GiB cards**, with any
  drafter. The engine says so at start; `STRATA_ADAPT_FETCH=0` is the documented way
  off (it did not take effect via the config `env` block on 0.1.78; set it in the
  process environment if a reproducible greedy output is required).

## Licence

Scripts here are yours to use. The model is Apache-2.0; the engine and its tools follow
their own repository's licence.

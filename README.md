# Qwen4-35B-A3B on one 16 GB card — Strata `q4_lite` + MTP or DFlash2

A working recipe for `unsloth/Qwen4-35B-A3B-GGUF` UD-Q4_K_M on a single 16 GB NVIDIA
card: the 40-layer trunk view, the `--compat-bf16` pack, and the flags that measured
best here. Two drafters work: the shipped **MTP** layer (default, one release
archive) and the **RadixArk Qwen4 DFlash2** drafter (opt-in, needs a source build, up to
+15% decode at depth and ~630 MiB less VRAM in the A/B below).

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
| engine | https://github.com/Niko1221/Strata/releases/tag/v0.2.26 — `strata-q4-lite-0.1.74-windows-x86_64-cuda-cuda13.tar.gz` |
| tools | same repo, `terminal/tools/`: `qwen4_split_gguf.py`, `iq_pack.py`, `mtp_qwen4_rt.py` |
| model card notes | https://unsloth.ai/docs/models/qwen4 |
| DFlash2 drafter (opt-in) | https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2 — 790 MB safetensors + config.json |
| DFlash2 engine | a **source build** of Strata (engine 0.1.78+) with `-DSTRATA_GEOMETRY=q4_lite`; see `scripts\15-build-engine-dflash2.ps1` |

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
  configs/engine.json                                  this repo (MTP)
  configs/engine-dflash2.json                          this repo (DFlash2)
```

## Run

```powershell
# 1. fetch the release engine, the two shards and the MTP sidecar
powershell -File scripts\00-fetch.ps1

# 2. the Strata checkout: the preparation tools and the server live there, not in the release archive
git clone --depth 1 --branch v0.2.26 https://github.com/Niko1221/Strata C:\src\Strata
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

# 6. replace the release engine with a DFlash2-capable source build (q4_lite geometry)
powershell -File scripts\15-build-engine-dflash2.ps1 -Strata C:\src\Strata

# 7. serve with the drafter on
powershell -File scripts\20-serve.ps1 -Strata C:\src\Strata -Drafter dflash2
```

Set `STRATA_HOME` to skip `-Strata`. The scripts use `.venv\Scripts\python.exe` when it exists
(`-Python` overrides): the tools need `numpy`, `regex` and `jinja2`, pinned in Strata's requirements. `20-serve.ps1 -Detached` waits for `/health`
(`-WaitSeconds`, default 600) and returns; `99-stop.ps1` stops it. `00-fetch.ps1` resumes
interrupted downloads, and falls back to .NET when `curl.exe` cannot verify the TLS chain
(a corporate proxy).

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

1. **A source build.** The 0.1.74 release checks every DFlash2 pack against the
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
- **The released engine cannot run the Qwen4 DFlash2 pack.** Its geometry check is
  Flash-Next-only; use the source build from step 6. The tap support (`--draft-tap
  block-input`) is already in current source, so no patches are needed.
- **`ADAPT_FETCH` makes text run-to-run non-deterministic on ≤16 GiB cards**, with any
  drafter. The engine says so at start; `STRATA_ADAPT_FETCH=0` is the documented way
  off (it did not take effect via the config `env` block on 0.1.78; set it in the
  process environment if a reproducible greedy output is required).

## Licence

Scripts here are yours to use. The model is Apache-2.0; the engine and its tools follow
their own repository's licence.

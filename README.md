# Qwen4-35B-A3B on one 16 GB card — Strata 0.2.26 (`q4_lite`) + MTP

A working recipe for `unsloth/Qwen4-35B-A3B-GGUF` UD-Q4_K_M on a single 16 GB NVIDIA
card: the 40-layer trunk view, the `--compat-bf16` pack, the Q8_0 MTP drafter, and the
flags that measured best here.

Measured on an RTX 5060 Ti 16 GB / 63.7 GB RAM / Windows, CUDA 13.4:

| test | result |
| --- | --- |
| decode, 512-token answer, short prompt | **102.2 tok/s** |
| decode at 60k prompt depth | 87.5 tok/s |
| decode at 83k prompt depth | 96.9 tok/s |
| prefill | ~2,400–2,600 tok/s |
| draft acceptance | **70%** (248/356) |
| context | 131,072 |

For comparison, the same weights on the older self-built engine (0.1.73, no drafter)
gave 62.2 tok/s and 20% acceptance.

## What you need

| thing | link |
| --- | --- |
| model | https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF (UD-Q4_K_M) |
| MTP sidecar | https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/blob/main/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf |
| engine | https://github.com/Niko1221/Strata/releases/tag/v0.2.26 — `strata-q4-lite-0.1.74-windows-x86_64-cuda-cuda13.tar.gz` |
| tools | same repo, `terminal/tools/`: `qwen4_split_gguf.py`, `iq_pack.py`, `mtp_qwen4_rt.py` |
| model card notes | https://unsloth.ai/docs/models/qwen4 |

Rough disk: 35.2 GB of shards (23.7 + 11.5) + 1.9 GB MTP + 21.5 GB trunk view + 0.8 GB pack.

## Layout this recipe expects

```
qwen4-strata/
  models/qwen4-35b-a3b-UD-Q4_K_M/*.gguf      the two published shards
  models/qwen4-35b-a3b-UD-Q4_K_M/trunk40.gguf          written by the splitter
  models/qwen4-35b-a3b-UD-Q4_K_M/mtp/rt/               written by mtp_qwen4_rt.py
  packs/qwen4-35b-a3b-trunk40/                         written by iq_pack.py (with tokenizer/)
  data/expert-profile-40x256.bin                       neutral profile
  engine/strata.exe + DLLs                             extracted release
  configs/engine.json                                  this repo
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

## Licence

Scripts here are yours to use. The model is Apache-2.0; the engine and its tools follow
their own repository's licence.

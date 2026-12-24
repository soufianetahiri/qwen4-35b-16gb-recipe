# The models this recipe can run. Dot-sourced by 00-fetch, 10-prepare and 20-serve.
#
# Every entry is a Qwen4-35B-A3B GGUF with the layout of unsloth's: two shards named
# Qwen4-35B-A3B-<quant>-0000N-of-00002.gguf in a <quant> folder. Each model gets its own
# folder under models\ and its own pack; the MTP sidecar, the expert profile and the
# DFlash2 pack are the base model's and are shared.
$RecipeModels = [ordered]@{
    "unsloth" = @{
        Base      = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main"
        Dir       = "qwen4-35b-a3b-{0}"
        Pack      = "qwen4-35b-a3b-trunk40"
        ModelName = "qwen4-35b-a3b-unsloth-{0}"
    }
    "huihui-abliterated" = @{
        Base      = "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth"
        Dir       = "huihui-qwen4-35b-a3b-abliterated-{0}"
        Pack      = "huihui-qwen4-35b-a3b-abliterated-trunk40"
        ModelName = "huihui-qwen4-35b-a3b-abliterated-{0}"
    }
}

function Get-RecipeModel([string]$Model, [string]$Quant) {
    if (-not $RecipeModels.Contains($Model)) {
        throw "unknown -Model '$Model' (known: $($RecipeModels.Keys -join ', '))"
    }
    $m = $RecipeModels[$Model]
    @{
        Base      = $m.Base
        Dir       = $m.Dir -f $Quant
        Pack      = $m.Pack
        ModelName = ($m.ModelName -f $Quant).ToLower()
        # the drafter sidecar is published with the base model only
        MtpBase   = $RecipeModels["unsloth"].Base
        MtpDir    = ($RecipeModels["unsloth"].Dir -f $Quant) + "\mtp"
    }
}

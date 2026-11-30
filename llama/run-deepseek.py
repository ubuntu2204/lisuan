#!/usr/bin/env python3
"""运行本地 DeepSeek 模型，默认使用砺算 GPU + Vulkan 全层推理。"""

import argparse
import os
from pathlib import Path

from presets import PRESETS, get_preset

DEFAULT_MODEL = Path(__file__).with_name("models") / "causallm_14b.Q4_1.gguf"
GF_ICD = Path("/usr/share/vulkan/icd.d/gf_icd.x86_64.json")


def main() -> int:
    parser = argparse.ArgumentParser(description="本地 DeepSeek 推理（默认 GPU）")
    parser.add_argument("prompt", nargs="?", help="要发送给模型的问题；省略时从标准输入读取")
    parser.add_argument(
        "--model-path",
        type=Path,
        default=DEFAULT_MODEL,
        metavar="PATH",
        help="GGUF 模型路径（默认 causallm_14b.Q4_1）",
    )
    parser.add_argument("--cpu", action="store_true", help="强制使用 CPU")
    parser.add_argument("--preset", choices=PRESETS, default="general", help="场景预设，默认 general")
    parser.add_argument("--system-prompt", help="自定义系统提示词，覆盖场景预设")
    parser.add_argument("--max-tokens", type=int, help="最大生成长度，默认等于上下文长度")
    parser.add_argument("--temperature", type=float, help="采样温度，默认使用场景预设")
    parser.add_argument("--ctx-size", type=int, default=2048, help="上下文长度，默认 2048（受显存限制）")
    parser.add_argument("--threads", type=int, default=16)
    parser.add_argument("--gpu-layers", type=int, default=40, help="卸载到 GPU 的层数，默认 40（全部层）")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    preset = get_preset(args.preset)
    max_tokens = args.ctx_size if args.max_tokens is None else args.max_tokens
    temperature = preset["temperature"] if args.temperature is None else args.temperature
    system_prompt = preset["system_prompt"] if args.system_prompt is None else args.system_prompt
    if max_tokens <= 0:
        parser.error("max-tokens 必须大于 0")
    if max_tokens > args.ctx_size:
        parser.error("max-tokens 不能超过 ctx-size")
    if not 0 <= temperature <= 2:
        parser.error("temperature 必须在 0 到 2 之间")

    model_path = args.model_path.expanduser()
    if not model_path.is_file():
        parser.error(f"模型文件不存在：{model_path}")

    if not args.cpu:
        if not GF_ICD.is_file():
            parser.error(f"未找到砺算 Vulkan ICD：{GF_ICD}")
        os.environ.setdefault("VK_DRIVER_FILES", str(GF_ICD))
        os.environ.setdefault("VK_ICD_FILENAMES", str(GF_ICD))
        # gf 22.0.4 的 FP16 Vulkan 路径会产生错误输出，必须禁用。
        os.environ.setdefault("GGML_VK_DISABLE_F16", "1")

    from llama_cpp import Llama

    prompt = args.prompt if args.prompt is not None else input("你：").strip()
    if not prompt:
        parser.error("提示词不能为空")

    llm = Llama(
        model_path=str(model_path),
        n_ctx=args.ctx_size,
        n_threads=args.threads,
        n_gpu_layers=0 if args.cpu else args.gpu_layers,
        n_batch=512,
        n_ubatch=512,
        offload_kqv=True,
        # gf 驱动上 Flash Attention 会产生乱码，必须关闭。
        flash_attn=False,
        # 该 GGUF 没有内置 chat_template，但词表含 Qwen 的 <|im_start|>/<|im_end|>，
        # 必须用 ChatML，否则会回退到 llama-2 模板并循环输出 [INST] 片段。
        chat_format="chatml",
        verbose=args.verbose,
    )
    result = llm.create_chat_completion(
        messages=[
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": prompt},
        ],
        max_tokens=max_tokens,
        temperature=temperature,
        top_p=preset["top_p"],
    )
    print(result["choices"][0]["message"]["content"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

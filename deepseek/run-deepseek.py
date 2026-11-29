#!/usr/bin/env python3
"""运行本地 DeepSeek 模型，默认使用砺算 GPU + Vulkan。"""

import argparse
import os
from pathlib import Path

DEFAULT_MODEL = Path(__file__).with_name("models") / "DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf"
GF_ICD = Path("/usr/share/vulkan/icd.d/gf_icd.x86_64.json")


def main() -> int:
    parser = argparse.ArgumentParser(description="本地 DeepSeek 推理（默认 GPU）")
    parser.add_argument("prompt", nargs="?", help="要发送给模型的问题；省略时从标准输入读取")
    parser.add_argument(
        "--model-path",
        type=Path,
        default=DEFAULT_MODEL,
        metavar="PATH",
        help="GGUF 模型路径（默认使用 7B Q4_K_M 模型）",
    )
    parser.add_argument("--cpu", action="store_true", help="强制使用 CPU")
    parser.add_argument("--max-tokens", type=int, default=256)
    parser.add_argument("--ctx-size", type=int, default=4096)
    parser.add_argument("--threads", type=int, default=4)
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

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
        n_gpu_layers=0 if args.cpu else 99,
        verbose=args.verbose,
    )
    result = llm.create_chat_completion(
        messages=[{"role": "user", "content": prompt}],
        max_tokens=args.max_tokens,
        temperature=0.6,
        top_p=0.95,
    )
    print(result["choices"][0]["message"]["content"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

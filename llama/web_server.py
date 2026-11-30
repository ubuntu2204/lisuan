#!/usr/bin/env python3
"""通过局域网网页运行本地 DeepSeek 模型。"""

import argparse
import hmac
import ipaddress
import json
import os
import socket
import sys
import threading
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

from presets import PRESETS, get_preset

DEFAULT_MODEL_NAME = "causallm_14b.Q4_1"
DEFAULT_MODEL = Path(__file__).with_name("models") / "causallm_14b.Q4_1.gguf"
INDEX_FILE = Path(__file__).with_name("index.html")
GF_ICD = Path("/usr/share/vulkan/icd.d/gf_icd.x86_64.json")
MAX_REQUEST_BYTES = 1024 * 1024
DEFAULT_ALLOWED_NETWORK = ipaddress.ip_network("192.168.0.0/24")


def network_cidr(value: str) -> ipaddress.IPv4Network | ipaddress.IPv6Network:
    try:
        return ipaddress.ip_network(value, strict=False)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"无效网段：{value}") from exc


def parse_allowed_networks(values: list[str]) -> tuple[ipaddress.IPv4Network | ipaddress.IPv6Network, ...]:
    return tuple(network_cidr(value) for value in values)


def positive_int(value: str) -> int:
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError("必须为正整数")
    return number


def lan_address() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("8.8.8.8", 80))
            return sock.getsockname()[0]
    except OSError:
        return "127.0.0.1"


def create_handler(llm, model_name: str, n_ctx: int, backend: str, api_key: str | None,
                  preset: dict,
                  allowed_networks: tuple[ipaddress.IPv4Network | ipaddress.IPv6Network, ...] =
                  (DEFAULT_ALLOWED_NETWORK,)):
    inference_lock = threading.Lock()
    index_html = INDEX_FILE.read_bytes()

    class DeepSeekHandler(BaseHTTPRequestHandler):
        server_version = "DeepSeekLAN/1.0"

        def log_message(self, fmt: str, *args) -> None:
            sys.stderr.write(f"[{self.log_date_time_string()}] {fmt % args}\n")

        def _send_json(self, status: int, payload: dict) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _network_authorized(self) -> bool:
            try:
                address = ipaddress.ip_address(self.client_address[0])
            except ValueError:
                return False
            if address.is_loopback:
                return True
            return any(address in network for network in allowed_networks)

        def _require_allowed_network(self) -> bool:
            if self._network_authorized():
                return True
            self._send_json(403, {"error": "客户端网段不允许访问"})
            return False

        def _authorized(self) -> bool:
            if not api_key:
                return True
            supplied = self.headers.get("Authorization", "")
            expected = f"Bearer {api_key}"
            return hmac.compare_digest(supplied, expected)

        def _read_json(self) -> dict:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > MAX_REQUEST_BYTES:
                raise ValueError("请求体为空或超过 1 MiB 限制")
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            if not isinstance(payload, dict):
                raise ValueError("请求体必须是 JSON 对象")
            return payload

        @staticmethod
        def _messages(payload: dict) -> list[dict]:
            messages = payload.get("messages")
            if not isinstance(messages, list) or not messages:
                raise ValueError("messages 必须是非空数组")
            validated = []
            for message in messages:
                if not isinstance(message, dict):
                    raise ValueError("消息格式不正确")
                role = message.get("role")
                content = message.get("content")
                if role not in {"system", "user", "assistant"} or not isinstance(content, str):
                    raise ValueError("消息 role 或 content 不正确")
                validated.append({"role": role, "content": content})
            return validated

        def do_OPTIONS(self) -> None:
            if not self._require_allowed_network():
                return
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_GET(self) -> None:
            if not self._require_allowed_network():
                return
            path = urlparse(self.path).path
            if path in {"/", "/index.html"}:
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(index_html)))
                self.send_header("Cache-Control", "no-cache")
                self.end_headers()
                self.wfile.write(index_html)
                return
            if path == "/health":
                self._send_json(200, {
                    "ok": True,
                    "model": model_name,
                    "context": n_ctx,
                    "backend": backend,
                    "preset": preset["name"],
                    "preset_label": preset["label"],
                    "default_max_tokens": preset["max_tokens"],
                    "max_output_tokens": n_ctx,
                    "gpu_layers": getattr(self.server, "gpu_layers", 0),
                    "threads": getattr(self.server, "threads", 0),
                    "default_temperature": preset["temperature"],
                    "show_reasoning": preset["show_reasoning"],
                    "busy": inference_lock.locked(),
                })
                return
            if path == "/v1/models":
                if not self._authorized():
                    self._send_json(401, {"error": "未授权"})
                    return
                self._send_json(200, {
                    "object": "list",
                    "data": [{
                        "id": model_name,
                        "object": "model",
                        "created": 0,
                        "owned_by": "local",
                    }],
                })
                return
            self._send_json(404, {"error": "页面不存在"})

        def do_POST(self) -> None:
            if not self._require_allowed_network():
                return
            path = urlparse(self.path).path
            if path not in {"/api/chat", "/v1/chat/completions"}:
                self._send_json(404, {"error": "接口不存在"})
                return
            if not self._authorized():
                self._send_json(401, {"error": "API Key 不正确或缺失"})
                return
            try:
                payload = self._read_json()
                messages = self._messages(payload)
                messages.insert(0, {"role": "system", "content": preset["system_prompt"]})
                max_tokens = int(payload.get("max_tokens", preset["max_tokens"]))
                temperature = float(payload.get("temperature", preset["temperature"]))
                if not 1 <= max_tokens <= n_ctx:
                    raise ValueError(f"max_tokens 必须在 1 到 {n_ctx} 之间")
                if not 0 <= temperature <= 2:
                    raise ValueError("temperature 必须在 0 到 2 之间")
            except (ValueError, TypeError, json.JSONDecodeError) as exc:
                self._send_json(400, {"error": str(exc)})
                return

            if bool(payload.get("stream", False)):
                self._stream_chat(messages, max_tokens, temperature, inference_lock)
            else:
                self._chat(messages, max_tokens, temperature, inference_lock)

        def _chat(self, messages: list[dict], max_tokens: int, temperature: float,
                  lock: threading.Lock) -> None:
            try:
                with lock:
                    result = self.server.llm.create_chat_completion(
                        messages=messages,
                        max_tokens=max_tokens,
                        temperature=temperature,
                        top_p=preset["top_p"],
                    )
                    result["model"] = model_name
                self._send_json(200, result)
            except Exception as exc:
                traceback.print_exc()
                self._send_json(500, {"error": f"推理失败：{exc}"})

        def _stream_chat(self, messages: list[dict], max_tokens: int, temperature: float,
                         lock: threading.Lock) -> None:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("X-Accel-Buffering", "no")
            self.end_headers()
            self.close_connection = True
            try:
                with lock:
                    stream = self.server.llm.create_chat_completion(
                        messages=messages,
                        max_tokens=max_tokens,
                        temperature=temperature,
                        top_p=preset["top_p"],
                        stream=True,
                    )
                    for chunk in stream:
                        delta = chunk["choices"][0].get("delta", {})
                        content = delta.get("content")
                        if content:
                            data = json.dumps({"content": content}, ensure_ascii=False)
                            self.wfile.write(f"data: {data}\n\n".encode("utf-8"))
                            self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError):
                return
            except Exception as exc:
                traceback.print_exc()
                data = json.dumps({"error": f"推理失败：{exc}"}, ensure_ascii=False)
                try:
                    self.wfile.write(f"data: {data}\n\n".encode("utf-8"))
                except (BrokenPipeError, ConnectionResetError):
                    pass
            finally:
                try:
                    self.wfile.write(b"data: [DONE]\n\n")
                    self.wfile.flush()
                except (BrokenPipeError, ConnectionResetError):
                    pass

    return DeepSeekHandler


def main() -> int:
    parser = argparse.ArgumentParser(description="局域网网页版 DeepSeek（默认全 GPU + Vulkan）")
    parser.add_argument("--host", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    parser.add_argument(
        "--allow-network",
        action="append",
        metavar="CIDR",
        help="允许访问的网段，可重复指定；默认 192.168.0.0/24，本机回环始终允许",
    )
    parser.add_argument("--port", type=positive_int, default=8000, help="监听端口，默认 8000")
    parser.add_argument(
        "--model-path",
        type=Path,
        default=DEFAULT_MODEL,
        metavar="PATH",
        help="GGUF 模型路径，默认 causallm_14b.Q4_1",
    )
    parser.add_argument("--ctx-size", type=positive_int, default=2048, help="上下文长度，默认 2048（受显存限制）")
    parser.add_argument("--threads", type=positive_int, default=16, help="CPU 线程数，默认 16")
    parser.add_argument("--gpu-layers", type=int, default=40, help="卸载到 GPU 的层数，默认 40（全部层）")
    parser.add_argument("--api-key", default=os.environ.get("DEEPSEEK_API_KEY"), help="可选访问密钥")
    parser.add_argument("--preset", choices=PRESETS, default="copywriting", help="场景预设，默认 copywriting")
    parser.add_argument("--system-prompt", help="自定义系统提示词，覆盖场景预设")
    parser.add_argument("--max-tokens", type=positive_int, help="默认最大输出长度，默认等于上下文长度")
    parser.add_argument("--temperature", type=float, help="默认采样温度")
    parser.add_argument("--cpu", action="store_true", help="强制使用 CPU")
    args = parser.parse_args()
    allowed_networks = parse_allowed_networks(args.allow_network or [str(DEFAULT_ALLOWED_NETWORK)])

    preset = get_preset(args.preset)
    preset["name"] = args.preset
    if args.system_prompt is not None:
        preset["system_prompt"] = args.system_prompt
    preset["max_tokens"] = args.ctx_size
    if args.max_tokens is not None:
        if args.max_tokens > args.ctx_size:
            parser.error("max-tokens 不能超过 ctx-size")
        preset["max_tokens"] = args.max_tokens
    if args.temperature is not None:
        if not 0 <= args.temperature <= 2:
            parser.error("temperature 必须在 0 到 2 之间")
        preset["temperature"] = args.temperature

    model_path = args.model_path.expanduser()
    if not model_path.is_file():
        parser.error(f"模型文件不存在：{model_path}")
    if not INDEX_FILE.is_file():
        parser.error(f"网页文件不存在：{INDEX_FILE}")

    if not args.cpu:
        if not GF_ICD.is_file():
            parser.error(f"未找到砺算 Vulkan ICD：{GF_ICD}")
        os.environ.setdefault("VK_DRIVER_FILES", str(GF_ICD))
        os.environ.setdefault("VK_ICD_FILENAMES", str(GF_ICD))
        # gf 22.0.4 的 FP16 Vulkan 路径会产生错误输出，必须禁用。
        os.environ.setdefault("GGML_VK_DISABLE_F16", "1")

    from llama_cpp import Llama

    backend = "CPU" if args.cpu else "Vulkan / LISUAN 7G100"
    print(f"正在加载模型：{model_path}", flush=True)
    print(f"后端：{backend}；上下文：{args.ctx_size}；场景：{preset['label']}", flush=True)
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
        verbose=True,
    )

    handler = create_handler(
        llm, DEFAULT_MODEL_NAME if model_path == DEFAULT_MODEL else model_path.name,
        args.ctx_size, backend, args.api_key, preset, allowed_networks
    )
    server = ThreadingHTTPServer((args.host, args.port), handler)
    server.daemon_threads = True
    server.llm = llm
    server.gpu_layers = 0 if args.cpu else args.gpu_layers
    server.threads = args.threads

    address = lan_address() if args.host in {"0.0.0.0", "::"} else args.host
    print("\n模型加载完成，网页服务已启动：", flush=True)
    print(f"  本机：http://127.0.0.1:{args.port}", flush=True)
    print(f"  局域网：http://{address}:{args.port}", flush=True)
    print(f"  允许网段：{', '.join(str(network) for network in allowed_networks)}；本机回环始终允许", flush=True)
    if args.api_key:
        print("  访问密钥：已启用（网页右上角输入）", flush=True)
    elif args.host not in {"127.0.0.1", "localhost", "::1"}:
        print("  警告：当前未设置 API Key，允许网段内的设备均可访问服务。", flush=True)
    print("按 Ctrl+C 停止服务。\n", flush=True)

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n正在停止服务……", flush=True)
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

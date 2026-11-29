# 本地 DeepSeek 模型

本目录存放可在砺算 7G100 上离线运行的 DeepSeek 蒸馏模型、启动脚本和验证记录。

## 默认模型（7B）

| 项目 | 配置 |
| --- | --- |
| 模型 | DeepSeek-R1-Distill-Qwen-7B |
| 量化格式 | Q4_K_M（4-bit） |
| 文件 | `models/DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf` |
| 推理引擎 | llama-cpp-python 0.3.38 |
| 默认后端 | Vulkan / 砺算 7G100 |
| 上下文长度 | 4096 tokens |
| CPU 线程 | 4 |

说明：本目录默认安装的是 **DeepSeek R1 蒸馏版 7B**，不是参数量更大的 DeepSeek Flash。选择该模型是为了适配本机 16 GiB 内存并完成实际推理验证。另已下载 14B Q4_K_M 作为可选模型，通过 `--model-path` 选择，不改变默认值。

## 目录结构

```text
deepseek/
├── README.md
├── index.html
├── run-deepseek.sh
├── run-deepseek.py
├── serve-deepseek.sh
├── web_server.py
├── models/
│   ├── DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf
│   └── DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf
├── src/
│   └── llama_cpp_python-0.3.38/
└── build/
    ├── llama_cpp/
    └── vulkan-dev/
```

`src/` 保存 llama-cpp-python 的解压源码；`build/` 保存已编译的 Python 包、Vulkan 动态库和本次使用的 Vulkan 编译依赖。GGUF 模型和源码压缩包仅保留在本机，不纳入 Git；克隆仓库后需自行下载模型。

## 使用方法

直接发送一个问题：

```bash
./deepseek/run-deepseek.sh '用一句话介绍你自己'
```

不传问题时，脚本会提示输入：

```bash
./deepseek/run-deepseek.sh
```

常用参数：

```bash
# 使用 14B 模型，并显式设置 4096 上下文
./deepseek/run-deepseek.sh '用一句话介绍你自己' \
  --model-path deepseek/models/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf \
  --ctx-size 4096

# 只调整上下文长度；模型路径省略时仍使用默认 7B
./deepseek/run-deepseek.sh '你好' --ctx-size 2048

# 限制最大生成长度
./deepseek/run-deepseek.sh '写一首短诗' --max-tokens 128

# 强制使用 CPU
./deepseek/run-deepseek.sh '你好' --cpu

# 显示 Vulkan 设备与模型加载日志
./deepseek/run-deepseek.sh '你好' --verbose
```

## 局域网网页访问

网页服务默认加载 **14B Q4_K_M**，监听 `0.0.0.0:8000`，无需安装 FastAPI、Uvicorn 或其他额外依赖。

启动：

```bash
./deepseek/serve-deepseek.sh
```

启动后，控制台会打印局域网地址。本机本次实测地址为：

```text
http://192.168.0.22:8000
```

同一局域网内的手机、电脑或其他设备可通过该地址打开聊天页面。页面支持多轮对话、流式输出、最大输出长度和温度调整，全部资源均在本地，不依赖外部 CDN。

常用参数：

```bash
# 更换端口
./deepseek/serve-deepseek.sh --port 8080

# 改用默认 7B 模型
./deepseek/serve-deepseek.sh \
  --model-path deepseek/models/DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf

# 调整上下文与 CPU 线程数
./deepseek/serve-deepseek.sh --ctx-size 4096 --threads 4

# 启用访问密钥（推荐用于共享局域网）
./deepseek/serve-deepseek.sh --api-key '请替换为足够长的随机密钥'

# 强制使用 CPU
./deepseek/serve-deepseek.sh --cpu
```

启用 `--api-key` 后，在网页右上角“访问密钥”中填写一次即可；密钥仅保存在当前浏览器的 `sessionStorage` 中。也可以通过环境变量 `DEEPSEEK_API_KEY` 提供密钥。

服务采用单模型推理锁，多个客户端共享同一个已加载模型，推理请求按顺序执行，避免同时占用显存。提供以下接口：

| 接口 | 用途 |
| --- | --- |
| `GET /` | 聊天网页 |
| `GET /health` | 模型、上下文、后端与忙闲状态 |
| `POST /api/chat` | 网页聊天接口，支持 SSE 流式输出 |
| `POST /v1/chat/completions` | OpenAI 兼容聊天接口 |
| `GET /v1/models` | OpenAI 兼容模型列表 |

安全说明：默认 HTTP 服务没有传输加密，仅应在可信局域网中使用，不要直接映射到公网。共享网络建议设置 `--api-key`，并通过系统防火墙限制 8000 端口。服务以前台方式运行，按 `Ctrl+C` 停止。

### 网页服务验证结果（2026-11-29）

- 本机与局域网地址 `192.168.0.22:8000` 均可访问，监听地址为 `0.0.0.0:8000`。
- `/health` 返回 14B 模型、4096 上下文和 `Vulkan / LISUAN 7G100` 后端。
- 推理进程加载 `libvulkan_gf.so`、`libSC.so`，未加载 llvmpipe。
- 服务常驻时实测显存约 `10.041 GiB`，低于 12 GiB 总量。
- OpenAI 兼容非流式接口返回 `chat.completion`，流式接口正确输出 SSE 并以 `[DONE]` 结束。
- 浏览器实际发送“只回复：浏览器验证成功”，流式生成最终回复“浏览器验证成功。”，控制台无错误或警告。

## GPU 加速配置

`run-deepseek.py` 默认执行以下配置：

- 设置 `VK_DRIVER_FILES` 和 `VK_ICD_FILENAMES` 为砺算 ICD：
  `/usr/share/vulkan/icd.d/gf_icd.x86_64.json`
- 设置 `GGML_VK_DISABLE_F16=1`
- 设置 `n_gpu_layers=99`，尽可能将全部模型层卸载到 GPU

### 为什么禁用 FP16

砺算 gf 22.0.4 的 Vulkan FP16 路径在 llama.cpp 中会产生错误输出。禁用 FP16 后，GPU 推理结果与 CPU 推理结果一致。

## 验证结果

已在本机完成以下验证：

- Vulkan 设备：`LISUAN 7G100 Series Graphics (gf)`
- 模型层数：`29/29 layers offloaded to GPU`
- 模型缓冲区：约 `4168 MiB`
- KV Cache：约 `224 MiB`
- 计算缓冲区：约 `335 MiB`
- 进程加载：`libvulkan_gf.so`、`libSC.so`
- 未加载：`libvulkan_lvp.so`、`libLLVM`
- 推理退出码：`0`

同题顺序测试（生成 64 tokens）：

| 后端 | 总耗时 | CPU 时间 | 峰值 RSS |
| --- | ---: | ---: | ---: |
| CPU | 10.89 秒 | 47.23 秒 | 约 4.79 GiB |
| GPU | 10.15 秒 | 7.23 秒 | 约 4.51 GiB |

GPU 模式下 CPU 计算时间降低约 85%。短问答的总耗时受模型加载影响，提升不明显；更长生成任务通常能更明显体现 GPU 收益。

## 14B Q4_K_M 实测（2026-11-29）

### 模型与运行条件

| 项目 | 配置 |
| --- | --- |
| 模型 | DeepSeek-R1-Distill-Qwen-14B |
| 量化格式 | Q4_K_M（4-bit） |
| 文件 | `models/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf` |
| 文件大小 | 8,988,109,984 字节（约 8.37 GiB） |
| SHA-256 | `67a7933cf2ad596a393c8e13b30bc4da2d50b283e250b78554aed18817eca31c` |
| 下载来源 | [ModelScope / unsloth GGUF](https://modelscope.cn/models/unsloth/DeepSeek-R1-Distill-Qwen-14B-GGUF) |
| 推理引擎 | llama-cpp-python 0.3.38 |
| 后端 | Vulkan / 砺算 7G100，12 GiB 显存 |
| 上下文长度 | 4096 tokens |
| 最大生成长度 | 128 tokens |

模型文件大小和 SHA-256 均与上游 LFS 元数据一致。

复现命令：

```bash
./deepseek/run-deepseek.sh '请从1数到200，只输出数字，用空格分隔，不要解释。' \
  --model-path deepseek/models/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf \
  --ctx-size 4096 --max-tokens 128 --verbose
```

### Vulkan 加速验证

- 日志确认设备为 `Vulkan0 (LISUAN 7G100 Series Graphics)`。
- `49/49 layers offloaded to GPU`，没有模型层回退到 CPU。
- 推理进程加载了 `libvulkan_gf.so` 和 `libSC.so`。
- 未加载 `libvulkan_lvp.so` 或 `libLLVM`，未使用 llvmpipe 软件渲染。
- 推理退出码为 `0`；另以 512 tokens 上限完成一句话自我介绍测试，正常输出最终答案。

### 显存占用

显存数据通过 `/dev/dri/renderD128` 的 `DRM_IOCTL_GF_QUERY_VRAM_INFO` 查询，推理期间每 50 ms 采样一次。

| 项目 | 实测值 |
| --- | ---: |
| 推理前桌面基线 | 0.679 GiB |
| 推理期间峰值 | 9.927 GiB |
| 本次推理新增峰值 | 9.248 GiB |
| 12 GiB 显存剩余空间 | 约 2.073 GiB |
| 推理结束后占用 | 0.679 GiB |

llama.cpp 报告的主要缓冲区：

| 缓冲区 | 大小 | 所在内存 |
| --- | ---: | --- |
| Vulkan 模型权重 | 8148.38 MiB | GPU 显存 |
| Vulkan KV Cache | 768.00 MiB | GPU 显存 |
| Vulkan 计算缓冲区 | 372.01 MiB | GPU 显存 |
| CPU Mapped 模型缓冲区 | 417.66 MiB | 系统内存 |
| Host 计算缓冲区 | 52.02 MiB | 系统内存 |

GPU 可见缓冲区合计约 9288.39 MiB；与驱动实际采样峰值之间的差额主要为分配粒度、驱动开销和其他 GPU 客户端占用。

### 生成速度

本次测试未清空文件缓存，采用最终一次完整运行的 llama.cpp 计时结果：

| 阶段 | Tokens | 耗时 | 速度 |
| --- | ---: | ---: | ---: |
| 模型加载 | — | 6.192 s | — |
| Prompt 处理 | 25 | 6.192 s | 4.04 tokens/s |
| 逐 Token 生成 | 127 | 10.946 s | 11.60 tokens/s |
| llama.cpp 总计 | 152 | 17.216 s | — |
| 外部端到端墙钟时间 | — | 19.756 s | — |

端到端时间包含 Python 启动、模型加载、推理和进程退出。多次 128 tokens 测试的生成速度均约为 11.5～11.6 tokens/s。

结论：本机 12 GiB 显存可以完整容纳 DeepSeek-R1-Distill-Qwen-14B-Q4_K_M，并在 4096 上下文下稳定使用砺算 Vulkan 硬件加速；剩余显存约 2.07 GiB，继续提高上下文长度前需要重新评估 KV Cache 增长。

## 依赖

当前机器已安装：

```bash
python3 -m pip install --user --break-system-packages \
  llama-cpp-python==0.3.38 huggingface-hub modelscope
```

llama-cpp-python 必须使用启用 Vulkan 后端的构建。重新安装时可使用：

```bash
CMAKE_ARGS='-DGGML_VULKAN=on -DGGML_NATIVE=ON' \
python3 -m pip install --user --break-system-packages \
  --force-reinstall --no-deps --no-cache-dir llama-cpp-python==0.3.38
```

如果系统缺少 Vulkan 开发包，需要先提供 `libvulkan-dev`、`glslc` 和 `spirv-headers`。本次使用的编译依赖已归档到：

```text
build/vulkan-dev/
```

如需直接使用本目录归档的编译产物，而不是系统用户目录中的安装版本，可设置：

```bash
PYTHONPATH=./deepseek/build ./deepseek/run-deepseek.sh '你好'
```

## 回退到 CPU

启动脚本支持随时回退，无需修改模型或卸载 GPU 后端：

```bash
./deepseek/run-deepseek.sh '你好' --cpu
```

CPU 回退只影响当前进程，不会修改系统全局环境变量。

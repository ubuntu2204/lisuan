# 本地 llama.cpp 模型

本目录存放可在砺算 7G100 上离线运行的本地大模型、启动脚本和验证记录。原 `deepseek/` 目录已更名为 `llama/`，脚本名与历史模型名保持原样。

## 默认模型

| 项目 | 配置 |
| --- | --- |
| 模型 | `causallm_14b.Q4_1` |
| 量化格式 | Q4_1（4-bit） |
| 文件 | `models/causallm_14b.Q4_1.gguf` |
| 推理引擎 | llama-cpp-python 0.3.38 |
| 默认后端 | Vulkan / 砺算 7G100 |
| 上下文长度 | 3072 tokens |
| 默认最大输出 | 3072 tokens |
| CPU 线程 | 16 |
| GPU 层数 | 40/40（全部层） |

默认模型已切换为 `causallm_14b.Q4_1.gguf`。该模型为 40 层、40 个 KV 注意力头，16K 上下文的 KV Cache 约需 12.5 GiB，会把 12 GiB 显存占满并卡死。在 40 层全 GPU 下，当前网页服务实测占用约 10.63 GiB，继续增加上下文的余量有限；默认上下文提升到 3072（KV Cache 约 2.34 GiB，预计总占用约 11.41 GiB），最大输出同步为 3072。推理仍由现有 llama-cpp-python Vulkan 后端完成。

## 目录结构

```text
llama/
├── README.md
├── index.html
├── presets.py
├── run-deepseek.sh
├── run-deepseek.py
├── serve-deepseek.sh
├── web_server.py
├── models/
│   ├── causallm_14b.Q4_1.gguf
│   ├── DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf
│   ├── DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf
│   └── huihui_ai-deepseek-r1-abliterated-14b.gguf -> Ollama blob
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
./llama/run-deepseek.sh '用一句话介绍你自己'
```

不传问题时，脚本会提示输入：

```bash
./llama/run-deepseek.sh
```

常用参数：

```bash
# 显式指定 14B Q4_K_M 模型，并设置 4096 上下文和输出上限
./llama/run-deepseek.sh '用一句话介绍你自己' \
  --model-path llama/models/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf \
  --ctx-size 4096 --max-tokens 2048

# 只调整上下文长度时，最大输出自动等于上下文长度
./llama/run-deepseek.sh '你好' --ctx-size 2048

# 限制最大生成长度
./llama/run-deepseek.sh '写一首短诗' --max-tokens 128

# 强制使用 CPU
./llama/run-deepseek.sh '你好' --cpu

# 显示 Vulkan 设备与模型加载日志
./llama/run-deepseek.sh '你好' --verbose
```

## 局域网网页访问

网页服务默认加载 **causallm_14b.Q4_1**，使用 **文案写作** 场景，监听 `0.0.0.0:8000`，仅允许 `192.168.0.0/24` 网段和本机回环访问，无需安装 FastAPI、Uvicorn 或其他额外依赖。

启动：

```bash
./llama/serve-deepseek.sh
```

启动后，控制台会打印局域网地址。本机本次实测地址为：

```text
http://192.168.0.22:8000
```

同一 `192.168.0.0/24` 局域网内的手机、电脑或其他设备可通过该地址打开聊天页面。页面支持多轮对话、流式输出、最大输出长度和温度调整，全部资源均在本地，不依赖外部 CDN。

常用参数：

```bash
# 更换端口
./llama/serve-deepseek.sh --port 8080

# 更换允许访问的网段（可重复指定）
./llama/serve-deepseek.sh --allow-network 192.168.1.0/24

# 显式指定默认模型（省略时相同）
./llama/serve-deepseek.sh \
  --model-path llama/models/causallm_14b.Q4_1.gguf

# 改用旧版 7B 模型
./llama/serve-deepseek.sh \
  --model-path llama/models/DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf

# 默认即为 3072 上下文、16 线程、40 层 GPU
./llama/serve-deepseek.sh --ctx-size 3072 --threads 16 --gpu-layers 40

# 需要更长上下文时同时降低 GPU 层数，避免 KV Cache 撑满显存
./llama/serve-deepseek.sh --ctx-size 4096 --gpu-layers 24

# 启用访问密钥（推荐用于共享局域网）
./llama/serve-deepseek.sh --api-key '请替换为足够长的随机密钥'

# 强制使用 CPU
./llama/serve-deepseek.sh --cpu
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

安全说明：服务按 TCP 连接的真实客户端 IP 限制网段，不信任 `X-Forwarded-For` 等转发头；本机回环始终允许。默认 HTTP 服务没有传输加密，仅应在可信局域网中使用，不要直接映射到公网。共享网络建议设置 `--api-key`，并通过系统防火墙限制 8000 端口。服务以前台方式运行，按 `Ctrl+C` 停止。

### 网页服务验证结果（2026-11-29）

- 本机与局域网地址 `192.168.0.22:8000` 均可访问，监听地址为 `0.0.0.0:8000`。
- `/health` 返回 14B 模型、4096 上下文和 `Vulkan / LISUAN 7G100` 后端。
- 推理进程加载 `libvulkan_gf.so`、`libSC.so`，未加载 llvmpipe。
- 服务常驻时实测显存约 `10.041 GiB`，低于 12 GiB 总量。
- OpenAI 兼容非流式接口返回 `chat.completion`，流式接口正确输出 SSE 并以 `[DONE]` 结束。
- 浏览器实际发送“只回复：浏览器验证成功”，流式生成最终回复“浏览器验证成功。”，控制台无错误或警告。
- 网段控制已验证：本机回环和 `192.168.0.22` 返回 200，`192.168.1.1`、`10.0.0.1` 判定为拒绝，GET/POST/OPTIONS 的拒绝路径返回 403，无效 CIDR 在加载模型前被拒绝。

### 默认模型切换（2026-11-30）

- 默认模型：`huihui_ai/deepseek-r1-abliterated:14b`，GGUF 内部名称为 `DeepSeek R1 Distill Qwen 14B Abliterated v2`。
- 模型来源：Ollama 已下载 blob `sha256-38b5e20078675a1e3040eced1859e432b423ec732c42f5dab03b0a8ae7ba1bdd`，通过 `models/huihui_ai-deepseek-r1-abliterated-14b.gguf` 符号链接引用。
- Ollama 服务直接推理实测为 `100% CPU`；本项目继续使用 llama-cpp-python 的砺算 Vulkan 后端，避免退回 CPU。
- GGUF 兼容性测试通过：4096 上下文，15 次生成约 10.58 tokens/s，日志确认 `Vulkan0` 计算缓冲区。
- 网页服务复测通过：`/health` 与 `/v1/models` 返回 `huihui_ai/deepseek-r1-abliterated:14b`，OpenAI 兼容非流式响应也返回同一模型名；SSE 流式输出以 `[DONE]` 正常结束。
- 切换模型时（4096 上下文、全 GPU）复测进程加载 `libvulkan_gf.so`、`libSC.so`，未加载 `libvulkan_lvp.so` 或 `libLLVM`；日志确认 `49/49 layers offloaded to GPU`。
- 若 Ollama 模型被清理，重新执行 `ollama pull huihui_ai/deepseek-r1-abliterated:14b`，并确认上述符号链接目标存在。

### 切换到 causallm_14b.Q4_1（2026-11-30）

- 默认模型：`models/causallm_14b.Q4_1.gguf`（GGUF 内部名 `causallm_14b`，40 层，40 个 KV 注意力头，文件约 8.40 GiB）。
- 直接沿用此前的 16384 上下文会卡死：KV Cache 按 `2 × 层数 × KV 头数 × head_dim × 2 bytes × ctx` 计算，16384 时约 12.5 GiB，已超过 12 GiB 显存总量。
- 默认值已从 2048 提升到 3072（KV Cache 约 2.34 GiB），最大输出同步为 3072；命令行与网页服务均已同步。
- 显存核算：当前常驻网页服务在 2048 上下文下占用约 10.629 GiB / 12 GiB；每增加 1 token 的 KV Cache 约 0.781 MiB，3072 相对 2048 多 1024 tokens，预计增加约 0.781 GiB，总占用约 11.41 GiB，余量约 0.59 GiB。4096 会再增加约 1.56 GiB 而超出 12 GiB，因此没有采用。
- 需要 4096 或更长上下文时必须同时降低 `--gpu-layers`，例如 `--ctx-size 4096 --gpu-layers 24`，把部分层留在 CPU；不要单独把上下文调回 16384。
- 2048 配置下实测短推理退出码 0；采样 `/dev/dri/renderD128` 的 `GF_QUERY_VRAM_INFO`，显存从基线 0.751 GiB 升到峰值 10.482 GiB。3072 配置因当前网页服务占用显存未做独立复测，数值为按 KV 增量推算，待服务停止后可复核。
- 网页服务冒烟测试：`/health` 返回 `causallm_14b.Q4_1`、40 层、`Vulkan / LISUAN 7G100`，OpenAI 兼容接口正常返回。
- 聊天模板：该 GGUF 没有 `tokenizer.chat_template`，llama-cpp-python 会回退到 `llama-2`，导致回复里循环输出 `</s>[INST]` 片段。词表实际含 `<|im_start|>`(151644)、`<|im_end|>`(151645)，因此两个入口都显式指定 `chat_format="chatml"`；格式化结果为 `<|im_start|>system ... <|im_end|>\n<|im_start|>user ... <|im_end|>\n<|im_start|>assistant\n`，停止词 `<|im_end|>`。
- 上述历史验证段落（49 层、16K 上下文）记录的是旧默认模型，不适用于当前默认模型。

## 场景预设

场景定义集中在 `presets.py`，网页服务和命令行入口共用。

| 预设 | 默认温度 | 默认最大输出 | 网页显示 |
| --- | ---: | ---: | --- |
| `general` | 0.6 | 3072 tokens（启动时的上下文覆盖） | 通用助手，显示推理过程 |
| `copywriting` | 0.8 | 3072 tokens（启动时的上下文覆盖） | 文案写作，只显示最终文案 |

`copywriting` 会注入中文文案策划系统提示词，要求模型识别受众、渠道、卖点和语气；信息不足时先提出关键问题，否则直接输出可用文案。网页会在流式输出中隐藏 `<think>...</think>`，避免思考过程遮挡正文。API 响应仍保留完整内容，便于其他客户端自行决定是否展示推理过程。

网页服务默认使用文案场景，也可显式切换或覆盖参数：

```bash
# 文案写作（默认）
./llama/serve-deepseek.sh --preset copywriting

# 通用助手
./llama/serve-deepseek.sh --preset general

# 提高文案创作的输出预算和温度
./llama/serve-deepseek.sh --preset copywriting --max-tokens 1280 --temperature 0.9

# 自定义系统提示词
./llama/serve-deepseek.sh --preset copywriting \
  --system-prompt '你是一名专业电商文案策划，默认输出3个版本。'
```

命令行入口默认仍是通用场景，使用文案预设的方式：

```bash
./llama/run-deepseek.sh '为一款手冲咖啡写3条小红书标题' \
  --preset copywriting --max-tokens 1024 --temperature 0.8
```

实测提示：14B 推理模型生成短文案时仍可能先消耗数百 tokens 思考。默认最大输出固定等于上下文长度（当前 3072 tokens），网页不再提供修改入口；命令行和 API 仍可按需显式降低。

## GPU 加速配置

`run-deepseek.py` 默认执行以下配置：

- 设置 `VK_DRIVER_FILES` 和 `VK_ICD_FILENAMES` 为砺算 ICD：
  `/usr/share/vulkan/icd.d/gf_icd.x86_64.json`
- 设置 `GGML_VK_DISABLE_F16=1`
- 设置 `n_gpu_layers=40`，将全部 40 层卸载到 GPU
- 设置 `n_batch=512`、`n_ubatch=512`、`offload_kqv=True`
- 保持 F16 KV Cache；关闭 Flash Attention（gf 驱动上会产生乱码）
- 默认 `n_ctx=3072`、`n_threads=16`，最大输出 3072 tokens（受显存限制）

### 为什么禁用 FP16

砺算 gf 22.0.4 的 Vulkan FP16 路径在 llama.cpp 中会产生错误输出。禁用 FP16 后，GPU 推理结果与 CPU 推理结果一致。

## 长输出与全 GPU 加速（2026-11-30，旧默认模型）

本机配置为 Hygon C86-4G（16 线程）、约 15 GiB 内存和砺算显卡。以下记录针对旧默认模型 `huihui_ai-deepseek-r1-abliterated:14b`：将全部 49 层模型放到 GPU，配合 16K F16 KV Cache，避免 CPU/GPU 分层带来的生成开销：

| 项目 | 默认值 |
| --- | ---: |
| 上下文 | 16384 tokens |
| 默认最大输出 | 16384 tokens |
| 网页/API 最大输出 | 16384 tokens |
| GPU 层数 | 49/49 |
| CPU 线程 | 16 |
| GPU 模型缓冲区 | 8148 MiB |
| GPU KV Cache | 3072 MiB（F16） |
| GPU 计算缓冲区 | 2640 MiB |
| GPU Host 计算缓冲区 | 76 MiB |
| CPU 映射模型缓冲区 | 418 MiB |

优化前 40/49 层混合推理实测约 3.72 tokens/s；全 GPU 配置实测约 11.0 tokens/s，提升约 3 倍。512 tokens 写作测试生成 498 tokens，耗时约 45.3 秒，输出内容完整连贯。

Flash Attention 与 Q8 KV Cache 组合虽然能达到约 9.5 tokens/s，但在 gf 驱动上会产生乱码，因此默认关闭；仅量化 K Cache 收益有限，也未采用。

验证结果：`/health` 返回 16384 上下文、16384 默认输出、49 GPU 层和 16 线程；优化后网页服务实测生成约 10.88 tokens/s，256 tokens 总耗时约 35.5 秒（含约 11.8 秒提示词处理）。`max_tokens=4096` 的非流式和 SSE 流式请求均成功，`max_tokens=16385` 返回 400。运行进程加载 `libvulkan_gf.so`、`libSC.so`，未加载 llvmpipe。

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
./llama/run-deepseek.sh '请从1数到200，只输出数字，用空格分隔，不要解释。' \
  --model-path llama/models/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf \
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
PYTHONPATH=./llama/build ./llama/run-deepseek.sh '你好'
```

## 回退到 CPU

启动脚本支持随时回退，无需修改模型或卸载 GPU 后端：

```bash
./llama/run-deepseek.sh '你好' --cpu
```

CPU 回退只影响当前进程，不会修改系统全局环境变量。

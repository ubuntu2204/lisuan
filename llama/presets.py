"""本地 DeepSeek 的场景预设。"""

PRESETS = {
    "general": {
        "label": "通用助手",
        "system_prompt": (
            "你是一个严谨、清晰的中文助手。默认使用简体中文，先准确理解问题，再给出直接、实用的回答。"
            "信息不足时先提出关键问题，不要编造事实。"
        ),
        "temperature": 0.6,
        "max_tokens": 16384,
        "top_p": 0.95,
        "show_reasoning": True,
    },
    "copywriting": {
        "label": "文案写作",
        "system_prompt": (
            "你是一名专业中文文案策划，擅长品牌文案、广告语、社交媒体、产品详情页和短视频脚本。\n"
            "工作要求：\n"
            "1. 先识别目标受众、投放渠道、语气和核心卖点；关键信息不足时，先问 1～3 个简短问题。\n"
            "2. 直接输出可以使用的文案正文，除非用户要求，不解释创作过程，不写冗长分析。\n"
            "3. 避免陈词滥调、夸张承诺、重复表述和空洞形容词。\n"
            "4. 用户要求多个版本时，提供角度明显不同的版本，并简要标注适用场景。\n"
            "5. 默认使用简体中文，保留用户指定的平台风格和字数限制。"
        ),
        "temperature": 0.8,
        "max_tokens": 16384,
        "top_p": 0.95,
        "show_reasoning": False,
    },
}


def get_preset(name: str) -> dict:
    return dict(PRESETS[name])

#!/usr/bin/env python3
"""生成四个端侧预设声音的参考音（设计第 7 版增补）。

做法：用 Breeze TTS 2（BreezeBlue，「声音设计」：按文字描述造一个声音）把固定句第 1 版
「今天天气真不错，吃完早饭我想到楼下的公园里走走。」念四遍，每个预设一种描述、一个选定的随机种子。
App 里再由 ZipVoice 照着这段参考音零样本克隆，念出闹钟的话（PresetVoiceEngine）。

输出：App/ModelAssets/presets/{yujie,loli,qingnian,zhongnian}.wav（24kHz 单声道 16-bit），被 git 忽略。
文件名必须和 App/AguClock/Voice/PresetVoiceEngine.swift 里的 PresetVoices 一致；
念的句子必须和 PresetVoices.referenceText（MyVoiceScript 第 1 版）一字不差，否则克隆质量会悄悄变差。

许可：Breeze TTS 2 仅限研究与非商用，用它生成的参考音同样不能商用（见 App 的「开源许可与致谢」）。

环境（只能在 Apple Silicon 的 Mac 上跑）：
  1. 建一个 Python 虚拟环境并装上 mlx-audio：python3 -m venv .venv && .venv/bin/pip install mlx-audio
  2. 先联网下载一次模型 mlx-community/Breeze-TTS-2-mlx（第一次跑时去掉下面的 HF_HUB_OFFLINE，
     或预先 huggingface-cli download mlx-community/Breeze-TTS-2-mlx）；之后离线即可
  3. 用这个环境的 python 跑（在仓库根目录）：
       <你的虚拟环境>/bin/python scripts/make-preset-voices.py            # 写进 App/ModelAssets/presets/
       <你的虚拟环境>/bin/python scripts/make-preset-voices.py <输出目录>  # 写到别处（比如先试听）

想换某个声音：改它的描述或种子，生成后自己听，满意了再替换；换了文件要真机重新验收预设。
"""
import os
import sys
import wave

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import mlx.core as mx
import numpy as np
from mlx_audio.tts import load

MODEL = "mlx-community/Breeze-TTS-2-mlx"
SAMPLE_RATE = 24000
# 固定句第 1 版（MyVoiceScript.sentences[1]）。永远是第 1 版，不跟着 currentVersion 走
REF = "今天天气真不错，吃完早饭我想到楼下的公园里走走。"

# 文件名 → (声音描述, 选定的种子)。顺序和 PresetVoices 一致：御姐、萝莉、青年、中年
VOICES = {
    "yujie": ("成熟性感的年轻女性，二十七八岁，声音低沉有磁性，慵懒温柔，普通话标准，语速自然", 1),
    "loli": ("十五六岁的可爱少女，声音清脆甜美、音调偏高，活泼俏皮，普通话标准，语速自然", 1),
    "qingnian": ("二十多岁的阳光帅气男青年，声音清朗干净有活力，普通话标准，语速自然", 1),
    "zhongnian": ("四十多岁的成熟稳重中年男性，声音浑厚低沉、温和可靠，普通话标准，语速自然", 2),
}


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "App", "ModelAssets", "presets")
    os.makedirs(out, exist_ok=True)
    model = load(MODEL)
    for name, (instruct, seed) in VOICES.items():
        mx.random.seed(seed)
        chunks = model.generate(text=REF, instruct=instruct, cfg_scale=4, temperature=0.9,
                                max_tokens=400, split_pattern=None)
        audio = np.concatenate([np.array(r.audio, dtype=np.float32) for r in chunks])
        path = os.path.join(out, f"{name}.wav")
        with wave.open(path, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(SAMPLE_RATE)
            w.writeframes((np.clip(audio, -1, 1) * 32767).astype(np.int16).tobytes())
        print(f"{name}.wav  种子 {seed}  {len(audio) / SAMPLE_RATE:.2f} 秒", flush=True)
    print(f"完成：{out}")


if __name__ == "__main__":
    main()

#!/bin/bash
# 校验端侧语音用的模型文件（设计 7.7、第 7 版增补），只校验、不下载：
#   1. ZipVoice 模型（App/ModelAssets/zipvoice/，5 个文件约 190MB）：四个预设声音和「我的声音」都靠它；
#   2. 四个预设声音的参考音（App/ModelAssets/presets/，4 个 wav），由 scripts/make-preset-voices.py 生成。
#
# 用法：scripts/fetch-models.sh
#
# 文件都被 git 忽略，编译时以文件夹形式打进 App 包。
# 这一步可以跳过：缺了不算失败，App 照常编译、运行——ZipVoice 缺就只有系统声音；某个参考音缺就是那个预设不可用。
#
# ZipVoice 只在 GitHub Releases 上有，国内很慢，这个脚本不下载它：
# 5 个文件都在且 SHA-256 对得上 → 通过；缺了或对不上 → 打印下载地址并跳过。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# 注意：紧挨中文的变量一律写成 ${var}，否则 bash 3.2 在 UTF-8 下会把全角字符并进变量名
[ -z "${1:-}" ] || { echo "不认识的参数：${1}（这个脚本不带参数）" >&2; exit 1; }

sha_of() { shasum -a 256 "${1}" | awk '{print $1}'; }

# ===== ZipVoice（只校验，不下载） =====
ZIP_DEST="${ROOT}/App/ModelAssets/zipvoice"
ZIP_FILES="
encoder.int8.onnx f2de9a761a85e5ddd125dee6e05bad1c7ee92c11b83b4d775dab216a6aa41379
decoder.int8.onnx 3cc2e08a96610d7ea1b227398e97cdbbe0414499741d3aec0b8113db2a2ab251
lexicon.txt c94b049d970e971acdc2a7e5e7b23ca594222a9d640e417c711f2ad1e7bb7d46
tokens.txt ce98c1afc5f7a20c2484dffdd68a1fff0a4a2cc707328833750c4476c37cdbda
vocos_24khz.onnx bcb3b970e384161c4d634f0bb9e999ff1c471b34c9bc0b1049a5014065ed3cc0
"
zip_ok=1
while read -r name sha; do
  [ -n "${name}" ] || continue
  target="${ZIP_DEST}/${name}"
  if [ ! -f "${target}" ]; then
    echo "缺少：zipvoice/${name}"
    zip_ok=0
  elif [ "$(sha_of "${target}")" != "${sha}" ]; then
    echo "校验不对：zipvoice/${name}（期望 ${sha}）"
    zip_ok=0
  else
    echo "已有，校验通过：zipvoice/${name}"
  fi
done <<EOF_ZIP
${ZIP_FILES}
EOF_ZIP

if [ "${zip_ok}" = 1 ]; then
  echo "ZipVoice 模型文件就绪：${ZIP_DEST}"
else
  cat <<EOF_HELP
ZipVoice 模型文件不全，已跳过（不影响其余功能，只是没有四个预设声音和「我的声音」）。需要的话手动下载：
  1. https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2
     解压后取出 encoder.int8.onnx、decoder.int8.onnx、lexicon.txt、tokens.txt
  2. https://github.com/k2-fsa/sherpa-onnx/releases/download/vocoder-models/vocos_24khz.onnx
下好后把这 5 个文件放进 ${ZIP_DEST}/，再跑一次本脚本校验。
EOF_HELP
fi

# ===== 四个预设声音的参考音（只校验在不在） =====
PRESET_DEST="${ROOT}/App/ModelAssets/presets"
preset_ok=1
for name in yujie.wav loli.wav qingnian.wav zhongnian.wav; do   # 和 PresetVoiceEngine.swift 的 PresetVoices 保持一致
  if [ -s "${PRESET_DEST}/${name}" ]; then
    echo "已有：presets/${name}"
  else
    echo "缺少：presets/${name}"
    preset_ok=0
  fi
done

if [ "${preset_ok}" = 1 ]; then
  echo "预设参考音就绪：${PRESET_DEST}"
else
  cat <<EOF_PRESET
预设参考音不全，已跳过（缺的那个预设显示不可用，其余照常）。要生成，在 Apple Silicon 的 Mac 上：
  1. 准备一个装了 mlx-audio 的 Python 环境（见 scripts/make-preset-voices.py 开头的说明）
  2. 用那个环境的 python 跑：python scripts/make-preset-voices.py
EOF_PRESET
fi

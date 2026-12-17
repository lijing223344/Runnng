# 现场测试语音

现场测试只播报固定语句。iPhone 按语言和完整文案读取本地声音，转换成训练音频引擎的采样率。中文和英文各 101 条，源文件位于 `Running/Resources/field-voice-*.plist`。每条数据为 24 kHz、单声道、有符号 16 位小端 PCM。测试或翻译有变化时应重新核对词表。

## 离线生成

文案来自应用的本地化文件。声音用 [Kokoro v1.1](https://huggingface.co/hexgrad/Kokoro-82M-v1.1-zh) 在本地合成。使用 [sherpa-onnx 提供的模型包](https://k2-fsa.github.io/sherpa/onnx/tts/all/Chinese-English/kokoro-multi-lang-v1_1.html) 和包内的 Apache 2.0 许可。中文使用说话人 6，英文使用说话人 0。模型、词典和 Python 工具均不随 App 分发。生成过程无需运动员资料。

使用 Python 3.11 和 Xcode，在仓库根目录运行以下命令。临时目录中保留独立候选文件，方便试听。

```bash
out="$(mktemp -d)"
bash tools/FieldVoice/catalog.sh > "$out/catalog.json"
python3 -m venv "$out/env"
"$out/env/bin/python" -m pip install sherpa-onnx==1.13.8 numpy==1.26.4
(
  set -e
  cd "$out"
  curl -fL -o model.tar.bz2 https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_1.tar.bz2
  echo 'b78e1ac42b852e839cceaafbe88f66806bf5860992d1d7b9a3f2ad1198427aed  model.tar.bz2' | shasum -a 256 -c -
  tar -xjf model.tar.bz2
) && "$out/env/bin/python" tools/FieldVoice/produce.py "$out/kokoro-multi-lang-v1_1" "$out/catalog.json" "$out/candidate"
```

生成工具按最短提示窗口调整速度，超过上限就报错。模型输出可能略有差异。用 Python 的 `plistlib` 读取每条声音并试听，重点核对级别数字、倒数、速度单位和 A、B、C 线的读音。确认后将候选文件复制到 `Running/Resources`，运行 `FieldTestSpeechRendererTests` 和启用 `PACECOACH_TIMING=1` 的音频测试。

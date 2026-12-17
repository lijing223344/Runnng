"""Build PaceCoach's two local PCM catalogs. Only the resulting plists ship."""
import argparse
import json
from pathlib import Path
import plistlib
import re

import numpy as np
import sherpa_onnx

SAMPLE_RATE = 24_000
SPEAKERS = {"zh": 6, "en": 0}


def number(value, language):
    whole, _, decimal = value.partition(".")
    n = int(whole)
    if language == "zh":
        digits = "零一二三四五六七八九"
        prefix = "" if n < 10 else (digits[n // 10] if n >= 20 else "") + "十"
        word = prefix + (digits[n % 10] if n % 10 or not n else "")
        return word + ("点" + "".join(digits[int(d)] for d in decimal) if decimal else "")
    words = ("zero one two three four five six seven eight nine ten eleven twelve thirteen "
             "fourteen fifteen sixteen seventeen eighteen nineteen").split()
    if n < 20:
        word = words[n]
    else:
        word = {2: "twenty", 3: "thirty"}[n // 10] + (" " + words[n % 10] if n % 10 else "")
    return word + (" point " + " ".join(words[int(d)] for d in decimal) if decimal else "")


def spoken(text, language):
    text = re.sub(r"\d+(?:\.\d+)?", lambda m: number(m[0], language), text)
    if language == "zh":
        return text.replace(" ", "") + ("。" if len(text) == 1 else "")
    # Keep the letter A distinct from the unstressed English article.
    # Short level calls need terminal punctuation for the final syllable.
    if text.startswith("Next start, line ") or text in {
        "Level one", "Level five", "Level six", "Level ten", "Level eleven"
    }:
        return text + "."
    return text.replace(". A to B", ". A, to B")


def engine(model):
    kokoro = sherpa_onnx.OfflineTtsKokoroModelConfig(
        model=str(model / "model.onnx"), voices=str(model / "voices.bin"),
        tokens=str(model / "tokens.txt"), data_dir=str(model / "espeak-ng-data"), lang="en",
        lexicon=",".join(str(model / f"lexicon-{lang}.txt") for lang in ("us-en", "zh")),
    )
    config = sherpa_onnx.OfflineTtsConfig(
        model=sherpa_onnx.OfflineTtsModelConfig(kokoro=kokoro, num_threads=2)
    )
    if not config.validate():
        raise ValueError("Check the Kokoro v1.1 model directory")
    return sherpa_onnx.OfflineTts(config)


def render(tts, language, text, limit):
    phrase = spoken(text, language)
    speed = 1.0
    for _ in range(4):
        audio = tts.generate(text=phrase, sid=SPEAKERS[language], speed=speed)
        samples = np.asarray(audio.samples, dtype=np.float32)
        if audio.sample_rate != SAMPLE_RATE or not samples.size or not np.isfinite(samples).all():
            raise ValueError(text)
        peak = np.abs(samples).max()
        if peak < 0.01:
            raise ValueError(f"Silent call {text}")
        audible = np.flatnonzero(np.abs(samples) > peak * 0.004)
        samples = samples[max(0, audible[0] - 480):audible[-1] + 1440]
        duration = len(samples) / SAMPLE_RATE
        minimum = 0.75 if text.startswith("Level ") else 0.15
        if duration < minimum:
            raise ValueError(f"Short call {text}")
        # Leave room for the conversion filter. Never cut a word to fit.
        if duration < limit - 0.035:
            print(language, text, phrase, round(speed, 3), round(duration, 3), round(limit, 3),
                  sep="\t", flush=True)
            return np.rint(samples * (29000 / peak)).astype("<i2").tobytes()
        speed *= duration / (limit - 0.08)
        if speed > 1.45:
            break
    raise ValueError(f"Cannot fit {text} in {limit:.3f} s")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    calls = json.loads(args.catalog.read_text())
    tts = engine(args.model)
    args.output.mkdir(parents=True, exist_ok=True)
    for language, phrases in calls.items():
        bank = {text: render(tts, language, text, window) for text, window in phrases.items()}
        if len(set(bank.values())) != len(phrases):
            raise ValueError(f"Repeated audio in {language}")
        path = args.output / f"field-voice-{language}.plist"
        path.write_bytes(plistlib.dumps(bank, fmt=plistlib.FMT_BINARY))


if __name__ == "__main__":
    main()

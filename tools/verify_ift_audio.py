"""Check the app's exported IFT schedules against local English recordings.

Requires ffmpeg, NumPy and SciPy. Both inputs are read-only. No audio is saved.
Run with --help for the expected paths.
"""

import argparse
import subprocess
from pathlib import Path

import numpy as np
from scipy.signal import fftconvolve


RATE = 8000


def onsets(samples, frequency, threshold, min_ms):
    """Find sustained narrow-band sounds with a 28 ms window and 1 ms hop."""
    n = int(0.028 * RATE)
    kernel = np.exp(2j * np.pi * frequency * np.arange(n) / RATE).astype("complex64")
    envelope = abs(fftconvolve(samples, kernel * 2 / n, mode="same"))
    indices = np.flatnonzero(envelope[::8] > threshold)
    groups = np.split(indices, np.flatnonzero(np.diff(indices) > 24) + 1)
    return [group[0] / 1000 for group in groups if len(group) >= min_ms]


def recording(path):
    audio = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(path.resolve()),
        "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-",
    ])
    samples = np.frombuffer(audio, dtype="<f4")
    m4a = path.suffix == ".m4a"
    tones = onsets(samples, 571.6, 0.35 if m4a else 0.46, 400)
    chords = onsets(samples, 1757, 0.05 if m4a else 0.061, 380)
    stages = []
    for tone in tones:
        if not stages or tone - stages[-1][-1] > 11:
            stages.append([])
        stages[-1].append(tone)
    if not stages:
        raise ValueError(f"{path.name}: no stage detected")
    events = []
    for stage in stages:
        # The line tone's third harmonic can leak into the chord band.
        # Require a separate sustained event after the final 610 ms beep.
        end = [t for t in chords if 29 <= t - stage[0] <= 32 and t > stage[-1] + 0.63]
        if len(end) != 1:
            raise ValueError(f"{path.name}: ambiguous stage ending after {stage[0]:.3f}s")
        events.extend(stage + end)
    return np.asarray(events) - events[0]


def schedule(path):
    rows = [line.split("\t", 1) for line in path.read_text().splitlines()]
    return np.array([float(t) for t, cue in rows if cue in {"levelStart", "beep", "stageEnd"}])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cues", type=Path, help="fieldtest-audio folder from FieldTestAudioAccuracyTests")
    parser.add_argument("audio", type=Path, help="directory with en_28m_8.m4a etc. or 28m_en_8.mp3 etc.")
    parser.add_argument("--limit-ms", type=float, default=10, help="maximum onset deviation (default 10 ms)")
    args = parser.parse_args()
    failed = False
    for court in ("28m", "40m"):
        for speed in (8, 10):
            track = args.audio / f"en_{court}_{speed}.m4a"
            if not track.exists():
                track = args.audio / f"{court}_en_{speed}.mp3"
            key = f"ift_{court}" + ("_10" if speed == 10 else "")
            heard = recording(track)
            expected = schedule(args.cues / f"{key}-cues.txt")
            if len(expected) != len(heard):
                print(f"{key}: expected {len(expected)} cues, detected {len(heard)}")
                failed = True
                continue
            errors = abs(heard - expected) * 1000
            print(f"{key}: {len(errors)} cues, median {np.median(errors):.2f} ms, "
                  f"p95 {np.percentile(errors, 95):.2f} ms, max {max(errors):.2f} ms")
            failed |= bool(max(errors) > args.limit_ms + 1e-6)
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())

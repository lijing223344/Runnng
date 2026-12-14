"""Check the exported field-test schedules against local Yo-Yo and SRBT tracks.

Uses the original English IR1, IE1/2 and Jovanović Beep Tests recordings.
IR2 can be checked against its table only. Requires NumPy, SciPy and ffmpeg.
For --tables install beautifulsoup4 and save the four theyoyotest.com tables as
table-IR1.htm, table-IR2.htm, table-IE1.htm and table-IE2.htm.
Does not modify or redistribute audio.
"""

import argparse
import subprocess
from pathlib import Path

import numpy as np
from scipy.signal import oaconvolve


def audio(path):
    data = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(path),
        "-ac", "1", "-ar", "8000", "-f", "f32le", "-",
    ])
    return np.frombuffer(data, dtype="<f4")


def onsets(x, frequency, threshold, minimum_ms):
    kernel = np.exp(2j * np.pi * frequency * np.arange(224) / 8000).astype("complex64")
    # Envelope at a 1 ms hop. Keep the leading edge of each sustained tone.
    envelope = abs(oaconvolve(x, kernel / 112, mode="same")[::8])
    indices = np.flatnonzero(envelope > threshold)
    groups = np.split(indices, np.flatnonzero(np.diff(indices) > 25) + 1)
    return np.array([g[0] / 1000 for g in groups if len(g) >= minimum_ms])


def compare(directory, key, path):
    rows = (directory / f"{key}-cues.txt").read_text().splitlines()
    # Ignore the app's closing flourish. The two adjacent SRBT horns
    # form one event in a narrow-band detector.
    expected = np.array([float(row.split("\t")[0]) for row in rows
                         if row.split("\t")[1] in ("levelStart", "beep", "stageEnd", "shuttleStart")])
    x = audio(path)
    yoyo = key.startswith("yoyo")
    if yoyo:
        found = onsets(x, 350, 0.3, 80)
    else:
        found = np.sort(np.concatenate((onsets(x, 157, 0.2, 500), onsets(x, 463, 0.3, 220))))
    if len(expected) != len(found):
        print(f"{key} expected {len(expected)}, detected {len(found)}")
        return False
    residual = (found - found[0] - expected) * 1000
    gap = abs(np.diff(residual)).max()
    peak = abs(residual).max()
    print(f"{key} {len(expected)} cues, max gap error {gap:.2f} ms, "
          f"max absolute error {peak:.2f} ms, last {residual[-1]:+.2f} ms")
    # Use nominal speed and fixed recoveries for Yo-Yo, not the recording's
    # accumulated rounding drift. Check SRBT against the entire recording.
    return gap <= 12 if yoyo else peak <= 10


def check_table(cues, tables, variant):
    from bs4 import BeautifulSoup

    page = BeautifulSoup((tables / f"table-{variant}.htm").read_bytes(), "html.parser")
    rows = [tr.find_all("td") for tr in page.find_all("tr")]
    printed = [[float(cell.get_text(strip=True)) for cell in row[-4:]] for row in rows if len(row) >= 5]
    path = cues / f"yoyo_{variant.lower()}-cues.txt"
    events = [line.split("\t") for line in path.read_text().splitlines()]
    levels = [float(k.split('"')[1]) for _, k in events if '.level("' in k]
    signals = [(float(t), k) for t, k in events if k in ("beep", "levelStart", "stageEnd", "shuttleStart")]
    expected_count = {"IR1": 91, "IR2": 67, "IE1": 114, "IE2": 114}[variant]
    recovery = 10 if variant.startswith("IR") else 5
    if len(signals) != 3 * expected_count or len(printed) != min(expected_count, 108):
        print(f"{variant} unexpected lengths: {len(printed)} printed, {len(signals)} tones")
        return False
    ok = True
    for i in range(expected_count):
        (start, kind), (turn, middle), (finish, end) = signals[3 * i:3 * i + 3]
        if kind == "levelStart" and levels:
            level, rep = levels.pop(0), 0
        elif not i or kind != "shuttleStart":
            return False
        rep += 1
        if middle != "beep" or end != "stageEnd" or not start < turn < finish:
            return False
        if abs(turn - (finish + start) / 2) > 2e-6:
            return False
        if i and abs(start - signals[3 * i - 1][0] - recovery) > 2e-6:
            return False
        actual = [level, rep, round(144 / (finish - start), 2), (i + 1) * 40]
        if i < len(printed):
            reference = printed[i].copy()
            # The IE1 table changes speed within level 6.5. The recording
            # maintains 10.75 km/h for all eight repetitions of this level.
            if variant == "IE1" and reference[0] == 6.5 and reference[2] == 10.5:
                print(f"IE1 row {i + 1}: printed 10.5, recording 10.75 km/h")
                reference[2] = 10.75
        else:
            # Both endurance tracks have one more six-repetition level.
            last = printed[-1]
            reference = [last[0] + 0.5, i - len(printed) + 1, last[2] + 0.25, (i + 1) * 40]
        if actual != reference:
            print(f"{variant} row {i + 1}: reference {reference}, got {actual}")
            ok = False
    print(f"{variant} {len(printed)} printed rows, {expected_count} shuttles in the app")
    return ok and not levels


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cues", type=Path)
    parser.add_argument("yoyo", type=Path)
    parser.add_argument("beep_tests", type=Path)
    parser.add_argument("--tables", type=Path, help="also verify the four Yo-Yo level tables")
    args = parser.parse_args()
    ie = args.yoyo / "YoYo Intermittent Endurance test"
    tracks = {"yoyo_ir1": args.yoyo / "YO-YO IR1.mp3", "yoyo_ie1": ie / "Track 1.mp3",
              "yoyo_ie2": ie / "Track 2.mp3"}
    for test, name in {
        "16m": "16m", "20m": "20m", "28m": "28m FIBA", "28_7m": "28m NBA", "30m": "30m",
    }.items():
        tracks["srbt_" + test] = args.beep_tests / f"Beep Test {name} with COD correction.mp3"
    tracks["srbt_20m_original"] = args.beep_tests / "Original 20m Beep Test.mp3"
    tracks["srbt_20m_1_2s"] = args.beep_tests / "Beep Test 20m with COD correction (Big Boys Time - 1.2sec).mp3"
    checks = [compare(args.cues, key, path) for key, path in tracks.items()]
    if args.tables:
        checks.extend(check_table(args.cues, args.tables, variant) for variant in ("IR1", "IR2", "IE1", "IE2"))
    return int(not all(checks))


if __name__ == "__main__":
    raise SystemExit(main())

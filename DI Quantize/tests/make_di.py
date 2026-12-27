# @noindex
"""Synthetic bass and guitar DI (plucked strings) with known, sloppy timing. Stdlib only.

usage: python make_di.py OUTDIR
Writes bass.wav, guitar.wav and truth.lua (true onset times in seconds).
120 BPM, so a 1/8 note is 0.25 s. Every take is played 30 ms late on average.
"""
import array, math, random, sys, wave
from pathlib import Path

SR = 48000
STEP = 0.25          # 1/8 at 120 BPM
LATE = 0.030


def pluck(freq, dur, amp, decay, rng):
    n = int(SR * dur)
    period = round(SR / freq)
    line = [rng.uniform(-1, 1) for _ in range(period)]
    for _ in range(2):  # soften the excitation a little
        line = [(line[i] + line[i - 1]) / 2 for i in range(period)]
    out = []
    for i in range(n):
        j = i % period
        v = line[j]
        line[j] = (v + line[(j + 1) % period]) * 0.5 * decay
        out.append(v * amp)
    lp = 0.0  # real strings lose their treble quickly: closing low-pass, 6 kHz -> 500 Hz
    for i in range(n):
        cut = 500 + 5500 * math.exp(-i / (0.05 * SR))
        lp += (1 - math.exp(-2 * math.pi * cut / SR)) * (out[i] - lp)
        out[i] = lp
    rel = int(SR * 0.008)  # the pick mutes the string just before the next note
    for k in range(rel):
        out[n - rel + k] *= 1 - k / rel
    return out


def render(path, freqs, seed, notes=32):
    rng = random.Random(seed)
    onsets = []
    for k in range(notes):
        onsets.append(0.5 + k * STEP + LATE + rng.uniform(-0.045, 0.045))
    buf = array.array("d", [0.0]) * int(SR * (onsets[-1] + 1.0))
    for k, t in enumerate(onsets):
        end = onsets[k + 1] if k + 1 < len(onsets) else t + 0.6
        palm = k % 8 >= 6
        note = pluck(freqs[k // 4 % len(freqs)], end - t, rng.uniform(0.45, 0.7),
                     0.985 if palm else 0.9995, rng)
        start = int(t * SR)
        for i, v in enumerate(note):
            buf[start + i] += v
    pcm = array.array("h", (int(max(-1, min(1, v + rng.gauss(0, 0.0003))) * 32767) for v in buf))
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())
    return onsets


out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
truth = {
    "bass": render(out / "bass.wav", [41.2, 55.0, 49.0, 36.7], 1),
    "guitar": render(out / "guitar.wav", [82.4, 110.0, 196.0, 146.8], 2),
}
(out / "truth.lua").write_text(
    "return {" + ",".join(f"{k}={{{','.join(f'{t:.5f}' for t in v)}}}" for k, v in truth.items()) + "}\n"
)

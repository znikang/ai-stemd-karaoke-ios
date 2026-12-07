#!/usr/bin/env python3
"""The built-in demo song (Karaoke/Demo/): written for this app and synthesized here, so
it has no rights issues. Gives App Review and new users something to sing at once,
without a song of their own or the separation model.

  demo_instrumental.m4a  伴奏 (drums, bass, chords)
  demo_vocals.m4a        the melody "sung" by a synth voice (導唱 and 音準評分 use it)
  demo_lyrics.json       SongLyrics, every character timed to its note

Needs numpy and ffmpeg.  python3 scripts/make_demo_song.py
"""
import json, os, subprocess, tempfile, wave
import numpy as np

OUT = os.path.join(os.path.dirname(__file__), "..", "Karaoke", "Demo")
RATE = 44100
BPM = 96
BEAT = 60 / BPM
BAR = 4 * BEAT
rng = np.random.default_rng(7)

# (text, [(midi, beats)] one per character) — each line is 2 bars (8 beats)
VERSE = [
    ("燈光一盞盞亮起", [(64, 1), (64, 1), (67, 1), (64, 1), (62, 1), (60, 1), (62, 2)]),
    ("麥克風握在手裡", [(60, 1), (62, 1), (64, 1), (64, 1), (67, 1), (64, 1), (62, 2)]),
    ("把今天的心情", [(64, 1), (65, 1), (67, 1), (69, 1), (67, 2), (64, 2)]),
    ("唱成一首歌曲", [(62, 1), (64, 1), (62, 1), (60, 1), (62, 2), (60, 2)]),
]
CHORUS = [
    ("點燃吧心中的火花", [(67, 1), (69, 1), (72, 1), (72, 1), (71, 1), (69, 1), (67, 1), (69, 1)]),
    ("跟著節拍大聲唱", [(69, 1), (69, 1), (67, 1), (64, 1), (67, 1), (69, 1), (67, 2)]),
    ("不管音準好不好", [(64, 1), (67, 1), (69, 1), (72, 1), (71, 1), (69, 1), (67, 2)]),
    ("開心就是滿分啦", [(67, 1), (69, 1), (67, 1), (64, 1), (62, 1), (64, 1), (60, 2)]),
]
# C  Am  F  G, one chord per bar
CHORDS = [[48, 52, 55], [45, 48, 52], [41, 45, 48], [43, 47, 50]]
INTRO_BARS, OUTRO_BARS = 4, 4
SONG_LINES = VERSE + CHORUS
BARS = INTRO_BARS + 2 * len(SONG_LINES) + OUTRO_BARS
N = int(BARS * BAR * RATE) + RATE


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def env(n, a=0.01, r=0.08):
    e = np.ones(n)
    na, nr = int(a * RATE), int(r * RATE)
    if na: e[:na] = np.linspace(0, 1, na)
    if nr and nr < n: e[-nr:] *= np.linspace(1, 0, nr)
    return e


def add(buf, start, sig):
    i = int(start * RATE)
    j = min(len(buf), i + len(sig))
    if j > i: buf[i:j] += sig[: j - i]


def lowpass(x, cutoff):
    a = np.exp(-2 * np.pi * cutoff / RATE)
    y = np.empty_like(x)
    acc = 0.0
    for k in range(len(x)):  # one-pole; short signals only
        acc = (1 - a) * x[k] + a * acc
        y[k] = acc
    return y


# ---- accompaniment
L = np.zeros(N); R = np.zeros(N)
for bar in range(BARS - 1):
    t0 = bar * BAR
    chord = CHORDS[bar % 4]
    playing = INTRO_BARS - 2 <= bar  # drums come in during the intro
    # drums: kick 1 & 3, snare 2 & 4, hi-hat eighths
    if playing:
        for b in range(4):
            if b in (0, 2):
                n = int(0.25 * RATE); tt = np.arange(n) / RATE
                f = 50 + 70 * np.exp(-tt * 30)
                k = np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-tt * 14) * 0.9
                add(L, t0 + b * BEAT, k); add(R, t0 + b * BEAT, k)
            else:
                n = int(0.18 * RATE); tt = np.arange(n) / RATE
                s = (rng.standard_normal(n) * 0.5 + np.sin(2 * np.pi * 190 * tt) * 0.4) * np.exp(-tt * 22) * 0.5
                add(L, t0 + b * BEAT, s); add(R, t0 + b * BEAT, s)
        for e in range(8):
            n = int(0.05 * RATE)
            h = np.diff(rng.standard_normal(n + 1)) * np.exp(-np.arange(n) / RATE * 80) * 0.08
            add(L, t0 + e * BEAT / 2, h * 1.2); add(R, t0 + e * BEAT / 2, h * 0.8)
    # bass: root in eighths
    if bar >= INTRO_BARS - 2:
        root = chord[0] - 12
        for e in range(8):
            n = int(BEAT / 2 * RATE * 0.9); tt = np.arange(n) / RATE
            ph = 2 * np.pi * hz(root) * tt
            s = (np.sin(ph) + 0.3 * np.sin(2 * ph)) * env(n, 0.005, 0.04) * 0.35
            add(L, t0 + e * BEAT / 2, s); add(R, t0 + e * BEAT / 2, s)
    # chords: soft saw pad, a bit wide
    n = int(BAR * RATE); tt = np.arange(n) / RATE
    pad = np.zeros(n)
    for m in chord:
        for det in (-0.08, 0.08):
            ph = (hz(m + 12) * (1 + det / 100) * tt) % 1.0
            pad += (2 * ph - 1) * 0.05
    pad = lowpass(pad, 1800) * env(n, 0.15, 0.3)
    add(L, t0, pad * 1.1); add(R, t0, pad * 0.9)

# ---- the "singer" + lyrics timing
V = np.zeros(N)
lines = []
for li, (text, notes) in enumerate(SONG_LINES):
    assert len(text) == len(notes), text
    t = (INTRO_BARS + 2 * li) * BAR
    words = []
    for ch, (m, beats) in zip(text, notes):
        dur = beats * BEAT
        n = int(dur * 0.92 * RATE); tt = np.arange(n) / RATE
        vib = 0.3 * np.sin(2 * np.pi * 5.5 * tt) * np.clip((tt - 0.15) / 0.2, 0, 1)  # semitones
        f = hz(m) * 2 ** (vib / 12)
        ph = 2 * np.pi * np.cumsum(f) / RATE
        s = sum(np.sin(k * ph) / k ** 1.3 for k in range(1, 7)) * env(n, 0.03, 0.08) * 0.22
        add(V, t, s)
        words.append({"t": int(round(t * 1000)), "d": int(round(dur * 0.92 * 1000)), "w": ch})
        t += dur
    lines.append({"t": words[0]["t"], "text": text, "words": words})

# ---- write
def m4a(name, left, right):
    peak = max(np.abs(left).max(), np.abs(right).max(), 1e-9)
    x = np.stack([left, right], axis=1) / peak * 0.85
    with tempfile.TemporaryDirectory() as d:
        w = os.path.join(d, "x.wav")
        with wave.open(w, "wb") as f:
            f.setnchannels(2); f.setsampwidth(2); f.setframerate(RATE)
            f.writeframes((x * 32767).astype("<i2").tobytes())
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", w, "-c:a", "aac", "-b:a", "160k",
                        os.path.join(OUT, name)], check=True)

os.makedirs(OUT, exist_ok=True)
m4a("demo_instrumental.m4a", L, R)
m4a("demo_vocals.m4a", V * 0.8, V * 0.8)
lyr = {"source": "demo", "trackName": "點燃吧", "artistName": "Fire卡啦Ok", "matched": 1.0,
       "lines": lines, "aligner": "iphone"}
with open(os.path.join(OUT, "demo_lyrics.json"), "w", encoding="utf-8") as f:
    json.dump(lyr, f, ensure_ascii=False, indent=1)
print("demo song:", BARS * BAR, "s,", len(lines), "lines")

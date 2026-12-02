#!/usr/bin/env python3
"""Writes a made-up song into a Songs/ folder for the simulator screenshots (CI only):
60 s of tones as source / instrumental / vocals WAVs, and word-timed lyrics."""
import json, math, os, struct, sys, wave

out = os.path.join(sys.argv[1], "Songs", "demo0000000000000000")
os.makedirs(out, exist_ok=True)
RATE, SECS = 44100, 60

def write(name, f):
    with wave.open(os.path.join(out, name), "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE)
        frames = bytearray()
        for i in range(RATE * SECS):
            v = max(-1, min(1, f(i / RATE)))
            s = int(v * 32000)
            frames += struct.pack("<hh", s, s)
        w.writeframes(bytes(frames))

beat = 0.5  # 120 BPM
def inst(t):
    kick = math.exp(-((t % beat) * 30)) * math.sin(2 * math.pi * 60 * t)
    pad = 0.15 * math.sin(2 * math.pi * 220 * t) + 0.1 * math.sin(2 * math.pi * 277 * t)
    return 0.5 * kick + pad
notes = [60, 62, 64, 65, 67, 65, 64, 62]
def voc(t):
    if t < 6 or (t % 8) > 6.5: return 0
    m = notes[int(t * 2) % len(notes)]
    return 0.3 * math.sin(2 * math.pi * 440 * 2 ** ((m - 69) / 12) * t)
write("instrumental.wav", inst)
write("vocals.wav", voc)
write("source.wav", lambda t: inst(t) + voc(t))

lines = ["月亮代表我的心", "你問我愛你有多深", "我愛你有幾分", "Sing along with me tonight", "星星點亮了夜空", "這是測試的歌詞"]
L = []
t = 6000
for text in lines:
    chars = text.split(" ") if text.isascii() else list(text)
    step = 6000 // len(chars)
    words = [{"w": c, "t": t + k * step, "d": step - 40} for k, c in enumerate(chars)]
    L.append({"t": t, "text": text, "words": words})
    t += 8000
json.dump({"source": "aligned", "trackName": "示範歌曲", "artistName": "", "lines": L, "aligner": "iphone"},
          open(os.path.join(out, "lyrics.json"), "w"), ensure_ascii=False)
json.dump({"key": "demo0000000000000000", "title": "示範歌曲（模擬器截圖）", "addedAt": 0},
          open(os.path.join(out, "song.json"), "w"), ensure_ascii=False)
print("demo song in", out)

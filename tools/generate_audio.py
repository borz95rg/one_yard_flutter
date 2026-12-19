"""Generate original, low-volume WAV effects and a seamless nature loop."""
import math
import random
import struct
import wave
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "assets" / "audio"
OUT.mkdir(parents=True, exist_ok=True)
RATE = 22050
rng = random.Random(47)


def save(name, samples):
    with wave.open(str(OUT / (name + ".wav")), "wb") as f:
        f.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        f.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples))


def cue(name, duration, tones, noise=0):
    data = []
    for i in range(int(RATE * duration)):
        t = i / RATE
        envelope = min(1, t * 70) * max(0, 1 - t / duration) ** 2
        signal = sum(math.sin(2 * math.pi * hz * t) for hz in tones) / len(tones)
        data.append(.28 * envelope * (signal + noise * rng.uniform(-1, 1)))
    save(name, data)


cue("build", .32, [180, 270, 540], .8)
cue("select", .12, [660, 880])
cue("notice", .65, [440, 660, 880])
cue("traffic", .45, [75, 112, 150], .35)
duration = 8
noise = [rng.uniform(-1, 1) for _ in range(RATE * duration)]
for _ in range(4):
    noise = [(noise[i - 1] + noise[i] + noise[(i + 1) % len(noise)]) / 3
             for i in range(len(noise))]
ambient = []
for i, n in enumerate(noise):
    t = i / RATE
    bird = 0
    for start in (1.1, 1.38, 4.7, 5.0, 6.3):
        u = t - start
        if 0 <= u < .18:
            bird += math.sin(2 * math.pi * (1500 * u + 1900 * u * u)) * math.sin(math.pi * u / .18) ** 2
    ambient.append(.16 * n + .055 * bird)
save("nature", ambient)

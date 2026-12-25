#!/usr/bin/env python3
import math
import os
import random
import struct
import wave

RATE = 44_100
FOLDER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "apps", "ClientApple", "Resources")


def ring(t, start, tones, decay):
    if t < start:
        return 0.0
    age = t - start
    return math.exp(-age / decay) * sum(level * math.sin(2 * math.pi * pitch * age) for pitch, level in tones)


def key(seconds, body, body_decay, release_at, seed):
    noise = random.Random(seed)
    samples = []
    count = round(RATE * seconds)
    for index in range(count):
        t = index / RATE
        strike = noise.uniform(-1, 1) * math.exp(-t / 0.0011)
        spring = ring(t, 0.0004, [(2_350, 0.35), (3_900, 0.18)], 0.0032)
        base = ring(t, 0.0009, body, body_decay)
        release = 0.35 * ring(t, release_at, [(2_900, 0.4), (4_600, 0.2)], 0.0018)
        fade = min(1.0, (count - 1 - index) / (0.006 * RATE))
        samples.append((0.55 * strike + spring + base + release) * fade)
    peak = max(abs(sample) for sample in samples)
    return [round(sample / peak * 0.5 * 32_767) for sample in samples]


def write(name, samples):
    with wave.open(os.path.join(FOLDER, name), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(struct.pack(f"<{len(samples)}h", *samples))


write("KeyPress.wav", key(0.040, [(310, 0.5), (720, 0.3)], 0.0070, 0.024, seed=1))
write("KeyPressWide.wav", key(0.055, [(185, 0.65), (430, 0.35)], 0.0110, 0.034, seed=2))

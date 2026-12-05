"""Find speech in the WAV files QEMU records from the guest's sound card.

QEMU is started with
    -audiodev wav,id=snd0,path=X.wav,out.frequency=16000,out.channels=1,out.format=s16
    -device intel-hda -device hda-duplex,audiodev=snd0
so every sample the guest plays lands in X.wav as 16 kHz mono 16-bit PCM,
which is also what the speech-to-text model wants.

QEMU writes the WAV header's two size fields only as it shuts down, if at all:
QEMU 11 left them 0 in every recording of the first ISO test run, and the
install tests read recordings while QEMU is still writing them. Python's wave
module trusts those fields, so read_pcm reads the file itself and takes the
data chunk to run to the end of the file.
"""

from __future__ import annotations

import array
import math
import struct
import wave
from dataclasses import dataclass

WINDOW_SECONDS = 0.05
# RMS (of 16-bit samples) above this counts as sound. Speech from espeak-ng at
# default volume is in the thousands; a silent stream is near zero.
THRESHOLD = 300


@dataclass
class Speech:
    voiced_seconds: float  # total time with sound
    first_sound: float | None  # seconds from the start of the file
    longest_gap: float  # longest silence between the first and last sound
    duration: float


def read_pcm(path: str) -> tuple[int, int, bytes]:
    """(sample rate, channels, PCM bytes) of a 16-bit PCM WAV file. The data
    chunk's size is used only when it is set and fits in the file."""
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise ValueError(f"{path}: not a WAV file")
    pos, rate, channels = 12, None, None
    while pos + 8 <= len(data):
        chunk, size = data[pos : pos + 4], struct.unpack_from("<I", data, pos + 4)[0]
        body = pos + 8
        if chunk == b"fmt ":
            fmt, channels, rate, _, _, bits = struct.unpack_from("<HHIIHH", data, body)
            if fmt != 1 or bits != 16:
                raise ValueError(f"{path}: expected 16-bit PCM, got format {fmt}, {bits} bits")
        elif chunk == b"data":
            if rate is None:
                raise ValueError(f"{path}: data chunk before fmt chunk")
            end = body + size if 0 < size <= len(data) - body else len(data)
            pcm = data[body:end]
            frame = 2 * channels
            return rate, channels, pcm[: len(pcm) - len(pcm) % frame]
        pos = body + size + (size & 1)
    raise ValueError(f"{path}: no data chunk")


def analyse(path: str, threshold: int = THRESHOLD) -> Speech:
    rate, channels, frames = read_pcm(path)
    samples = array.array("h", frames)
    if channels > 1:
        samples = samples[::channels]
    step = max(1, int(rate * WINDOW_SECONDS))
    voiced, first, last, gap, longest = 0, None, None, 0.0, 0.0
    for i in range(0, len(samples), step):
        chunk = samples[i : i + step]
        if not chunk:
            break
        rms = math.sqrt(sum(s * s for s in chunk) / len(chunk))
        t = i / rate
        if rms > threshold:
            voiced += 1
            if first is None:
                first = t
            if last is not None:
                longest = max(longest, gap)
            gap = 0.0
            last = t
        elif first is not None:
            gap += WINDOW_SECONDS
    return Speech(voiced * WINDOW_SECONDS, first, longest, len(samples) / rate)


def tail(path: str, start_seconds: float, out_path: str) -> str:
    """Copy the part of PATH after START_SECONDS into OUT_PATH."""
    rate, channels, pcm = read_pcm(path)
    frame = 2 * channels
    start = min(int(start_seconds * rate) * frame, len(pcm))
    with wave.open(out_path, "wb") as o:
        o.setnchannels(channels)
        o.setsampwidth(2)
        o.setframerate(rate)
        o.writeframes(pcm[start:])
    return out_path


def duration(path: str) -> float:
    rate, channels, pcm = read_pcm(path)
    return len(pcm) / (2 * channels * rate)

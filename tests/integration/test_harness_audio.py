"""Fast checks of the speech detector itself (no VM needed)."""

import array
import math
import wave

from harness import audio


def make_wav(path, segments, rate=16000):
    samples = array.array("h")
    for kind, seconds in segments:
        n = int(seconds * rate)
        if kind == "tone":
            samples.extend(int(8000 * math.sin(2 * math.pi * 440 * i / rate)) for i in range(n))
        else:
            samples.extend([0] * n)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(samples.tobytes())
    return str(path)


def test_finds_speech_and_gaps(tmp_path):
    wav = make_wav(tmp_path / "t.wav", [("sil", 2), ("tone", 1.5), ("sil", 3), ("tone", 1)])
    s = audio.analyse(wav)
    assert abs(s.first_sound - 2.0) < 0.06
    assert abs(s.voiced_seconds - 2.5) < 0.1
    assert abs(s.longest_gap - 3.0) < 0.1


def test_silence_is_silent(tmp_path):
    s = audio.analyse(make_wav(tmp_path / "s.wav", [("sil", 3)]))
    assert s.first_sound is None and s.voiced_seconds == 0


def test_tail(tmp_path):
    wav = make_wav(tmp_path / "t.wav", [("sil", 2), ("tone", 1.5), ("sil", 3), ("tone", 1)])
    s = audio.analyse(audio.tail(wav, 4, str(tmp_path / "tail.wav")))
    assert abs(s.voiced_seconds - 1.0) < 0.1


def zero_sizes(path):
    """Clear the RIFF and data sizes, as QEMU's wav audiodev leaves them."""
    with open(path, "r+b") as fh:
        for offset in (4, 40):
            fh.seek(offset)
            fh.write(b"\0\0\0\0")
    return path


def test_header_without_sizes(tmp_path):
    wav = zero_sizes(make_wav(tmp_path / "q.wav", [("sil", 2), ("tone", 1.5)]))
    s = audio.analyse(wav)
    assert abs(s.first_sound - 2.0) < 0.06
    assert abs(audio.duration(wav) - 3.5) < 0.01
    t = audio.analyse(audio.tail(wav, 3, str(tmp_path / "tail.wav")))
    assert abs(t.voiced_seconds - 0.5) < 0.1


def test_recording_still_being_written(tmp_path):
    """A data size larger than the file, and half a sample at the end."""
    wav = make_wav(tmp_path / "w.wav", [("tone", 1)])
    with open(wav, "r+b") as fh:
        fh.seek(40)
        fh.write((10**8).to_bytes(4, "little"))
        fh.seek(0, 2)
        fh.write(b"\x01")
    assert abs(audio.duration(wav) - 1.0) < 0.01

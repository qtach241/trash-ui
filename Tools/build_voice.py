"""Builds the addon's voice clips so they cut through game noise.

Input:
  Tools/Source/Voice/<folder>/<name>.mp3 (or .wav / .ogg)   the clips as recorded or generated
                                   (e.g. ElevenLabs MP3s), in the folder they are used from,
                                   Announce (a cooldown alert's whole line, "Slam ready in 3,
                                   2, 1") or Cast (a cast sound, the spell's name: "Death
                                   Wish"); <name> is the spell's name in lower case, spaces as
                                   underscores, other marks left out (death_wish)
Output:
  TrashUI/Media/Voice/<folder>/<name>.ogg   each clip processed:
      - high-pass at 150 Hz and a dip at 300 Hz: less rumble and mud, which game sounds bury
      - presence boost (+7 dB around 3 kHz) and an air shelf (+3 dB above 6 kHz): the range a
        voice is understood by, and where it rises above combat noise
      - compression, then the speech raised to TARGET_RMS dBFS with a look-ahead limiter
        keeping peaks under -1 dBFS: louder without clipping
  The length and the words' timing don't change. A clip already built from its current source
  (by the current script) is left as it is.
  TrashUI/VoiceClips.lua   each clip's length and where its speech starts and ends (s from the
                           clip's start), which the addon times the clips by: the game can't
                           tell how long a sound file is.

Usage: python Tools/build_voice.py   (needs numpy and soundfile)
"""
import glob
import os

import numpy as np
import soundfile as sf

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "Tools", "Source", "Voice")
OUTPUT = os.path.join(ROOT, "TrashUI", "Media", "Voice")
TIMINGS = os.path.join(ROOT, "TrashUI", "VoiceClips.lua")
TARGET_RMS = -12                          # dBFS, speech level after processing
CEILING = -1                              # dBFS, peak level
SPEECH_THRESHOLD = -35                    # dB below the peak counted as speech (timings)


def db(x):
    return 10 ** (x / 20)


def equalize(d, rate):
    spec = np.fft.rfft(d)
    f = np.maximum(np.fft.rfftfreq(len(d), 1 / rate), 1)
    gain = 1 / np.sqrt(1 + (150 / f) ** 8)                      # high-pass, 150 Hz, steep
    gain *= db(-3 * np.exp(-(np.log2(f / 300) / 0.8) ** 2))     # -3 dB mud at 300 Hz
    gain *= db(7 * np.exp(-(np.log2(f / 3000) / 0.9) ** 2))     # +7 dB presence at 3 kHz
    gain *= db(3 / (1 + (6000 / f) ** 2))                       # +3 dB air above 6 kHz
    return np.fft.irfft(spec * gain, len(d))


def compress(d, rate, threshold, ratio, attack, release):
    a, r = np.exp(-1 / (attack * rate)), np.exp(-1 / (release * rate))
    env = np.empty_like(d)
    e = 0.0
    for i, x in enumerate(np.abs(d)):
        e = a * e + (1 - a) * x if x > e else r * e + (1 - r) * x
        env[i] = e
    over = np.maximum(20 * np.log10(np.maximum(env, 1e-9)) - threshold, 0)
    return d * db(-over * (1 - 1 / ratio))


def speech_rms(d, rate):
    w = int(rate * 0.05)
    n = len(d) // w
    rms = np.sqrt((d[:n * w].reshape(n, w) ** 2).mean(axis=1))
    speech = rms[rms > rms.max() * 0.1]
    return np.sqrt((speech ** 2).mean())


def lookahead_limit(d, rate, ceiling, look=0.005):
    # Each sample gets the lowest gain needed within +-look s, smoothed but never above it, so
    # peaks are turned down before they arrive instead of being clipped.
    need = np.minimum(1.0, ceiling / np.maximum(np.abs(d), 1e-9))
    k = max(int(rate * look), 1)
    windows = np.lib.stride_tricks.sliding_window_view(np.pad(need, k, mode="edge"), 2 * k + 1)
    gain = windows.min(axis=1)
    kernel = np.hanning(2 * k + 1)
    kernel /= kernel.sum()
    gain = np.minimum(np.convolve(np.pad(gain, k, mode="edge"), kernel, mode="valid"), gain)
    out = d * gain
    return out * min(1.0, ceiling / np.abs(out).max())


def speech_span(d, rate):
    w = int(rate * 0.01)
    n = len(d) // w
    env = np.abs(d[:n * w]).reshape(n, w).max(axis=1)
    loud = np.nonzero(env > env.max() * db(SPEECH_THRESHOLD))[0]
    return loud[0] * 0.01, (loud[-1] + 1) * 0.01


def build(source, target):
    """Processes one clip; returns its length and speech start and end, in s."""
    d, rate = sf.read(source)
    if d.ndim > 1:
        d = d.mean(axis=1)
    y = equalize(d, rate)
    y /= np.abs(y).max()
    y = compress(y, rate, threshold=-24, ratio=3, attack=0.005, release=0.08)
    y *= db(TARGET_RMS) / speech_rms(y, rate)
    y = lookahead_limit(y, rate, db(CEILING))
    os.makedirs(os.path.dirname(target), exist_ok=True)
    sf.write(target, y, rate, format="OGG", subtype="VORBIS")
    start, end = speech_span(y, rate)
    print(f"{os.path.relpath(target, ROOT)}: {len(y) / rate:.2f} s, "
          f"speech {start:.2f}-{end:.2f} s, RMS {20 * np.log10(speech_rms(y, rate)):.1f} dBFS")
    return len(y) / rate, start, end


def write_timings(clips):
    lines = [
        "-- Generated by Tools/build_voice.py: do not edit by hand.",
        "-- The voice clips in Media/Voice, by <folder>/<name>: length, and where the speech starts",
        "-- and ends, in s from the clip's start.",
        "local _, ns = ...",
        "",
        "ns.VoiceClips = {",
    ]
    for key, (length, start, end) in sorted(clips.items()):
        lines.append(f'    ["{key}"] = {{ length = {length:.3f}, start = {start:.2f}, '
                     f'finish = {end:.2f} }},')
    lines.append("}")
    with open(TIMINGS, "w", newline="\r\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{os.path.relpath(TIMINGS, ROOT)}: {len(clips)} clips")


def measure(target):
    """Timings of a clip that is already built; returns its length and speech start and end."""
    y, rate = sf.read(target)
    if y.ndim > 1:
        y = y.mean(axis=1)
    start, end = speech_span(y, rate)
    return len(y) / rate, start, end


def up_to_date(source, target):
    """True when target was built after both source and this script changed (re-encoding an
    unchanged clip would only churn its bytes)."""
    if not os.path.exists(target):
        return False
    built = os.path.getmtime(target)
    return built >= os.path.getmtime(source) and built >= os.path.getmtime(__file__)


def main():
    sources = [p for p in glob.glob(os.path.join(SOURCE, "*", "*"))
               if os.path.splitext(p)[1].lower() in (".mp3", ".wav", ".ogg")]
    clips = {}
    for source in sorted(sources):
        folder = os.path.basename(os.path.dirname(source))
        name = os.path.splitext(os.path.basename(source))[0]
        target = os.path.join(OUTPUT, folder, name + ".ogg")
        if up_to_date(source, target):
            clips[f"{folder}/{name}"] = measure(target)
            print(f"{os.path.relpath(target, ROOT)}: up to date")
        else:
            clips[f"{folder}/{name}"] = build(source, target)
    write_timings(clips)


if __name__ == "__main__":
    main()

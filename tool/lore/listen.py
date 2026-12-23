"""What is said in every episode, with the time of every word.

    python listen.py OUT [EPISODES]      (OUT/eNN.tsv: from, to, words, sure)

Subtitles read from the picture miss lines; this hears them. An episode gets
its file only when it is whole, so it can be stopped and run again.
Needs faster-whisper (looked for in DIR/pylib first) and ffmpeg.
"""
import os
import subprocess
import sys
import time

here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(here, 'pylib'), here]


def clock(t):
    return f'{int(t // 60):02d}:{t % 60:05.2f}'


def hear(model, src, part=()):
    import numpy as np
    raw = subprocess.run(
        ['ffmpeg', '-nostdin', '-v', 'error', *part, '-i', src, '-vn',
         '-ac', '1', '-ar', '16000', '-f', 'f32le', '-'],
        stdout=subprocess.PIPE, check=True,
        creationflags=0x08004000 if os.name == 'nt' else 0).stdout
    # Shouts over loud music are what is looked for: a low bar for a voice.
    segs, _ = model.transcribe(
        np.frombuffer(raw, np.float32), language='ja', beam_size=3,
        word_timestamps=True, condition_on_previous_text=False,
        vad_filter=True, vad_parameters={'threshold': .3,
                                         'speech_pad_ms': 500})
    for s in segs:
        words = s.words or []
        a = words[0].start if words else s.start
        b = words[-1].end if words else s.end
        yield (clock(a), clock(b), s.text.strip(), f'{s.avg_logprob:.2f}',
               ' '.join(f'{clock(w.start)}{w.word.strip()}' for w in words))


def main():
    from faster_whisper import WhisperModel
    from cut_local import episodes
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    want = [int(x) for x in sys.argv[2].split(',')] if len(sys.argv) > 2 \
        else range(1, 51)
    model = WhisperModel('small', device='cpu', compute_type='int8',
                         cpu_threads=3,
                         download_root=os.path.join(here, 'speech_model'))
    all_eps, bad = episodes(), 0
    for n in want:
        name = f'{out}/e{n:02d}.tsv'
        if os.path.exists(name):
            continue
        t = time.time()
        if n not in all_eps:
            print(f'e{n:02d} NO FILE', flush=True)
            bad += 1
            continue
        try:
            rows = list(hear(model, all_eps[n]))
        except Exception as e:  # one bad episode does not stop the rest
            print(f'e{n:02d} FAIL {e}', flush=True)
            bad += 1
            continue
        with open(name + '.part', 'w', encoding='utf-8') as f:
            f.writelines('\t'.join(r) + '\n' for r in rows)
        os.replace(name + '.part', name)
        print(f'e{n:02d} {len(rows)} lines {time.time() - t:.0f}s', flush=True)
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()

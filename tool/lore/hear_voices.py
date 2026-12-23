"""Hears every voice of the list again, with two seconds around it.

    python hear_voices.py DIR OUT.tsv

A whole episode is heard in one go, and shouts over loud music fall out of it;
a short piece without the voice filter lets them through. For each piece one
line: name, title, the asked times, what is wrong, the words with their times.
Wrong: "cut start" / "cut end" - a word lies across the edge; "nothing".
What is in OUT already (same name and times) is not heard again.
"""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(here, 'pylib'), here]


def main():
    import numpy as np
    from faster_whisper import WhisperModel
    from cut_local import episodes, run, sec
    from listen import clock
    d, out = sys.argv[1:3]
    voices = json.load(open(f'{d}/voices.json', encoding='utf-8'))
    done = set()
    if os.path.exists(out):
        with open(out, encoding='utf-8') as f:
            done = {tuple(l.split('\t')[:3:2]) for l in f}
    src = episodes()
    model = WhisperModel('small', device='cpu', compute_type='int8',
                         cpu_threads=2,
                         download_root=os.path.join(here, 'speech_model'))
    with open(out, 'a', encoding='utf-8', buffering=1) as f:
        for v in sorted(voices, key=lambda v: v['ep']):
            for a, b in v['cut']:
                if (v['name'], f'{a}-{b}') in done:
                    continue
                x, y = sec(a), sec(b)
                t0 = max(0, x - 2)
                try:
                    raw = run(['-ss', f'{t0:.3f}', '-t', f'{y + 2 - t0:.3f}',
                               '-i', src[v['ep']], '-vn', '-ac', '1', '-ar',
                               '16000', '-f', 'f32le', '-'])
                except (KeyError, RuntimeError) as e:
                    print(v['name'], 'FAIL', repr(e)[:200], flush=True)
                    continue
                segs, _ = model.transcribe(
                    np.frombuffer(raw, np.float32), language='ja',
                    beam_size=5, word_timestamps=True, vad_filter=False,
                    condition_on_previous_text=False)
                words = [(w.start + t0, w.end + t0, w.word.strip())
                         for s in segs for w in s.words or []]
                wrong = []
                if any(p < x - .05 < q - .1 for p, q, _ in words):
                    wrong.append('cut start')
                if any(p + .1 < y + .05 < q for p, q, _ in words):
                    wrong.append('cut end')
                if not any(q > x and p < y for p, q, _ in words):
                    wrong.append('nothing')
                f.write('\t'.join([
                    v['name'], v['title'], f'{a}-{b}', ', '.join(wrong),
                    ' '.join(f'{clock(p)}{w}' for p, q, w in words)]) + '\n')
    print('whole', flush=True)


if __name__ == '__main__':
    main()

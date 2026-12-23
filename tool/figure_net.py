"""The figure network behind a pipe, for tool/figure_check_test.dart.

look: 'L' + 3*1024*1024 floats; ask: 'A' + n + points + labels -> masks, sure.
"""
import struct
import sys

import numpy as np
import onnxruntime as ort

opt = ort.SessionOptions()
opt.intra_op_num_threads = 4
look = ort.InferenceSession('assets/cut/look.onnx', opt)
ask = ort.InferenceSession('assets/cut/ask.onnx', opt)
i, o, seen = sys.stdin.buffer, sys.stdout.buffer, {}
while True:
    c = i.read(1)
    if c == b'L':
        x = np.frombuffer(i.read(3 * 1024 * 1024 * 4), np.float32)
        r = look.run(None, {'pixel_values': x.reshape(1, 3, 1024, 1024)})
        seen = dict(zip([v.name for v in look.get_outputs()], r))
        o.write(b'k')
    elif c == b'A':
        n = struct.unpack('<i', i.read(4))[0]
        p = np.frombuffer(i.read(n * 8), np.float32).reshape(1, 1, n, 2)
        l = np.frombuffer(i.read(n * 4), np.int32).reshape(1, 1, n)
        r = dict(zip([v.name for v in ask.get_outputs()], ask.run(None, {
            **seen, 'input_points': p, 'input_labels': l.astype(np.int64)})))
        o.write(r['pred_masks'].astype(np.float32).tobytes())
        o.write(r['iou_scores'].astype(np.float32).tobytes())
    else:
        break
    o.flush()

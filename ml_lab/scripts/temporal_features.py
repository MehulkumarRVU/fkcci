"""Per-frame features for temporal exercise models, shared by training (penn_train.py) and the live app.

Input: T x 33 x 4 MediaPipe world landmarks (x, y, z metres, visibility).
Output: T x 47 float32: 13 key joints hip-centred and torso-scaled (39) + 8 3D joint angles / pi.
"""
import math
import numpy as np

ANG = [(11, 13, 15), (12, 14, 16), (23, 25, 27), (24, 26, 28), (11, 23, 25), (12, 24, 26), (13, 11, 23), (14, 12, 24)]
KEY = [0, 11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28]
WIN = 32


def frame_feats(seq: np.ndarray) -> np.ndarray:
    s = np.array(seq, np.float32, copy=True)
    for t in range(len(s)):  # forward-fill frames with no detection
        if np.isnan(s[t]).any():
            s[t] = s[t - 1] if t else np.nan_to_num(s[t])
    p = s[:, :, :3] - (s[:, 23:24, :3] + s[:, 24:25, :3]) / 2
    sc = np.linalg.norm((p[:, 11] + p[:, 12]) / 2, axis=1, keepdims=True)[:, :, None] + 1e-6
    p = p / sc
    angs = []
    for a, b, c in ANG:
        u, v = p[:, a] - p[:, b], p[:, c] - p[:, b]
        cos = (u * v).sum(1) / (np.linalg.norm(u, axis=1) * np.linalg.norm(v, axis=1) + 1e-9)
        angs.append(np.arccos(np.clip(cos, -1, 1)) / math.pi)
    key = p[:, KEY].reshape(len(p), -1)
    return np.concatenate([key, np.stack(angs, 1)], 1).astype(np.float32)


def resample(f: np.ndarray, n: int = WIN) -> np.ndarray:
    return f[np.linspace(0, len(f) - 1, n).round().astype(int)]

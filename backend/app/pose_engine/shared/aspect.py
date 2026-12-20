"""Convert MediaPipe-normalised landmarks to one unit on both axes.

MediaPipe reports x as a fraction of the frame width and y as a fraction of the frame
height. Every angle or distance computed straight from those values is stretched on any
non-square frame (a 16:9 webcam bends a true 90 deg elbow by up to ~30 deg). Clients send
the frame size; this scales both axes to fractions of the frame's LONGER side, so angles
are exact at every ratio. On landscape frames x is unchanged, so thresholds measured
along x keep their previous meaning there; y-unit thresholds (e.g. BALANCE_LEVEL_DIFF)
are now in the same long-side unit.
"""
from typing import Dict, List, Optional


def to_frame_units(landmarks: List[Dict[str, float]], frame_width: Optional[int],
                   frame_height: Optional[int]) -> List[Dict[str, float]]:
    """Return landmarks with x and y in units of max(frame_width, frame_height).

    Without a frame size the landmarks are returned unchanged (older clients).
    """
    if not frame_width or not frame_height:
        return landmarks
    longest = float(max(frame_width, frame_height))
    sx, sy = frame_width / longest, frame_height / longest
    converted = []
    for landmark in landmarks:
        point = dict(landmark)
        if "x" in point:
            point["x"] = point["x"] * sx
        if "y" in point:
            point["y"] = point["y"] * sy
        converted.append(point)
    return converted

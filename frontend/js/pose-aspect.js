// PocketCoach AI - frame-shape correction for pose landmarks
//
// MediaPipe reports x as a fraction of the frame WIDTH and y as a fraction of the
// frame HEIGHT. Angles or distances computed straight from those values are stretched
// on any non-square camera (a 16:9 webcam bends a true 90 deg elbow by up to ~30 deg).
// toFrameUnits() rescales both axes to fractions of the frame's LONGER side so angles
// are exact at every ratio. Mirrors backend/app/pose_engine/shared/aspect.py; the
// backend converts raw landmarks itself when frame_width/frame_height are sent.

const PoseAspect = {
    toFrameUnits(landmarks, frameWidth, frameHeight) {
        if (!frameWidth || !frameHeight || !Array.isArray(landmarks)) return landmarks;
        const longest = Math.max(frameWidth, frameHeight);
        const sx = frameWidth / longest;
        const sy = frameHeight / longest;
        return landmarks.map((lm) => (lm ? { ...lm, x: lm.x * sx, y: lm.y * sy } : lm));
    },
};

// Body-relative distances, mirroring backend/app/pose_engine/shared/body_units.py.
// One body unit = max(torso length, 1.4 x shoulder width) in 2D, so distance checks
// give the same answer whether the athlete fills 30% or 90% of the frame.
// Landmarks must already be in frame units (toFrameUnits above).
const PoseBody = {
    VISIBILITY: 0.5,
    SHOULDER_WIDTH_FACTOR: 1.4,

    _torso(landmarks) {
        if (!Array.isArray(landmarks)) return null;
        const pts = [11, 12, 23, 24].map((i) => landmarks[i]);
        if (pts.some((p) => !p || !(p.visibility >= this.VISIBILITY))) return null;
        const [ls, rs, lh, rh] = pts;
        return {
            shoulders: [(ls.x + rs.x) / 2, (ls.y + rs.y) / 2],
            hips: [(lh.x + rh.x) / 2, (lh.y + rh.y) / 2],
            shoulderWidth: Math.hypot(ls.x - rs.x, ls.y - rs.y),
        };
    },

    bodyUnit(landmarks) {
        const t = this._torso(landmarks);
        if (!t) return null;
        const torso = Math.hypot(t.shoulders[0] - t.hips[0], t.shoulders[1] - t.hips[1]);
        const unit = Math.max(torso, this.SHOULDER_WIDTH_FACTOR * t.shoulderWidth);
        return unit > 1e-6 ? unit : null;
    },

    inBodyUnits(distance, unit) {
        return distance == null || !unit ? null : distance / unit;
    },

    // Angle of the hip-to-shoulder line from vertical, in degrees (0 = upright).
    torsoLeanDegrees(landmarks) {
        const t = this._torso(landmarks);
        if (!t) return null;
        const dx = Math.abs(t.shoulders[0] - t.hips[0]);
        const dy = Math.abs(t.shoulders[1] - t.hips[1]);
        if (dx < 1e-12 && dy < 1e-12) return null;
        return Math.atan2(dx, dy) * 180 / Math.PI;
    },
};

if (typeof window !== 'undefined') {
    window.PoseAspect = PoseAspect;
    window.PoseBody = PoseBody;
}

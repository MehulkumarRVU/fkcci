// Port of backend/app/pose_engine/shared/thresholds.py — distances are in body units.

const double balanceNarrowRatio = 0.8;
const double balanceWideRatio = 2.0;
const double balanceLevelDiff = 0.16;
const double hipRotationMin = 0.40;
const double tableTennisElbowDropMax = 0.32;
const double torsoLeanMaxDeg = 25.0;

"""Skills without technique rules, and skills nobody can score, say so instead of showing a number."""
import os
import sys

import pytest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from app.pose_engine.analyzer_factory import AnalyzerFactory
from app.routes.skills import SkillResponse
from tests.test_analysis_session_integrity import _analyze, _create, _login, _pose, client

NO_TECHNIQUE_CHECKS = [
    ("boxing", "Slip & Roll"), ("boxing", "Pivot Footwork"), ("boxing", "Combination Drills"),
    ("badminton", "Drop Shot"), ("badminton", "Defensive Block"), ("gym", "Rep Counting"),
]


@pytest.mark.parametrize("sport,skill", NO_TECHNIQUE_CHECKS)
def test_a_skill_without_technique_checks_has_no_technique_score(sport, skill):
    analyzer = AnalyzerFactory.get_analyzer(sport)
    frame = analyzer.analyze_frame_full(_pose(), skill)
    assert frame["technique_accuracy"] is None
    assert frame["score"] == frame["balance_score"] is not None
    session = analyzer.analyze_session([_pose()] * 4, skill, timestamps=[0, .5, 1, 1.5])
    assert session["technique_accuracy"] is None
    assert session["overall_score"] == session["balance_score"] is not None
    assert (session["reaction_score"], session["reaction_status"]) == (None, "not_measured")


def test_every_other_skill_still_has_a_technique_score():
    for sport in ("boxing", "badminton", "gym", "table_tennis", "stretching"):
        analyzer = AnalyzerFactory.get_analyzer(sport)
        for skill in analyzer.get_supported_skills():
            if (sport, skill) not in NO_TECHNIQUE_CHECKS:
                assert analyzer.analyze_frame_full(_pose(), skill)["technique_accuracy"] is not None, skill


def test_the_missing_technique_score_is_stored_as_missing():
    headers = _login("no_technique_user")
    session_id = _create(headers, skill="Slip & Roll")
    assert _analyze(headers, session_id, skill="Slip & Roll").status_code == 200
    saved = client.get(f"/api/sessions/{session_id}", headers=headers).json()
    assert saved["technique_accuracy"] is None
    assert saved["performance_score"] == saved["balance_score"] is not None


@pytest.mark.parametrize("sport,name,scorable", [
    ("boxing", "Jab", True),
    ("badminton", "Badminton Smash", True),  # the catalogue adds the sport to some names
    ("gym", "Squat Form", True),
    ("gym", "Bench Press", False),
    ("stretching", "Basic Stretching Technique", False),
    ("formula1", "Anything", False),
    ("no_such_sport", "Anything", False),
])
def test_the_catalogue_says_which_skills_can_be_scored(sport, name, scorable):
    skill = SkillResponse(
        id=1, name=name, sport_type=sport, description=None, technique_tips=None, common_mistakes=None,
        safety_warning=None, difficulty_level="beginner", primary_focus=None, is_active=True,
    )
    assert skill.model_dump()["scorable"] is scorable

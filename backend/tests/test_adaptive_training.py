from app.adaptive_training import (
    AdaptiveAnalysisConfig,
    AdaptiveProfileInput,
    evaluate_adaptive_frame,
    exercise_catalog,
    is_exercise_supported,
)


def _upper_body_frame():
    frame = [{"x": 0.0, "y": 0.0, "z": 0.0, "visibility": 0.0} for _ in range(33)]
    # Shoulder -> elbow -> wrist form a measurable straight arm.
    for index, x, y in ((11, 0.2, 0.4), (13, 0.2, 0.6), (15, 0.2, 0.8),
                        (12, 0.8, 0.4), (14, 0.8, 0.6), (16, 0.8, 0.8)):
        frame[index] = {"x": x, "y": y, "z": 0.0, "visibility": 0.95}
    return frame


def test_adaptive_catalog_exposes_supported_setups_without_new_category():
    exercise = exercise_catalog("table_tennis")["adaptive_racket_arm"]
    assert exercise["setups"] == ["standing", "seated", "wheelchair"]
    assert "required_landmarks" in exercise


def test_adaptive_exercise_support_is_category_specific():
    assert is_exercise_supported("boxing", "adaptive_punch")
    assert not is_exercise_supported("calisthenics", "adaptive_punch")
    assert not exercise_catalog("calisthenics")


def test_seated_adaptive_analysis_uses_partial_upper_body_requirements():
    config = AdaptiveAnalysisConfig(
        setup="seated",
        exercise="adaptive_racket_arm",
        camera_view="front",
    )
    result = evaluate_adaptive_frame(_upper_body_frame(), config)
    assert result["evaluation_status"] == "reliable"
    assert result["score"] is not None


def test_adaptive_analysis_rejects_missing_required_landmarks_without_score():
    config = AdaptiveAnalysisConfig(
        setup="wheelchair",
        exercise="adaptive_racket_arm",
        camera_view="front",
    )
    frame = _upper_body_frame()
    frame[16]["visibility"] = 0.0  # right wrist: the default (right-handed) measured arm
    result = evaluate_adaptive_frame(frame, config)
    assert result["score"] is None
    assert result["evaluation_status"] == "insufficient_evidence"


def _frame_with_bent_left_arm():
    """Right arm straight (180 degrees); left elbow bent to 90 degrees."""
    frame = _upper_body_frame()
    frame[15] = {"x": 0.4, "y": 0.6, "z": 0.0, "visibility": 0.95}
    return frame


def test_adaptive_exercises_measure_the_dominant_arm():
    frame = _frame_with_bent_left_arm()
    for exercise, setup in (
        ("adaptive_racket_arm", "seated"),
        ("adaptive_punch", "standing"),
        ("seated_upper_body_reach", "seated"),
        ("standing_upper_body_reach", "standing"),
    ):
        config = AdaptiveAnalysisConfig(setup=setup, exercise=exercise, camera_view="front")

        right = evaluate_adaptive_frame(frame, config, dominant_hand="right")
        assert right["observed_features"]["measured_side"] == "right"
        assert round(right["observed_features"]["dominant_elbow_angle"]) == 180

        left = evaluate_adaptive_frame(frame, config, dominant_hand="left")
        assert left["observed_features"]["measured_side"] == "left"
        assert round(left["observed_features"]["dominant_elbow_angle"]) == 90


def test_single_arm_exercise_only_requires_the_dominant_arm():
    config = AdaptiveAnalysisConfig(setup="seated", exercise="adaptive_racket_arm", camera_view="front")
    frame = _upper_body_frame()
    frame[16]["visibility"] = 0.0  # right wrist hidden
    assert evaluate_adaptive_frame(frame, config, dominant_hand="left")["evaluation_status"] == "reliable"
    assert evaluate_adaptive_frame(frame, config, dominant_hand="right")["score"] is None

    catalog = exercise_catalog("table_tennis")["adaptive_racket_arm"]
    assert catalog["required_landmarks_by_hand"] == {"left": [11, 13, 15], "right": [12, 14, 16]}


def test_adaptive_profile_does_not_require_medical_information():
    profile = AdaptiveProfileInput(enabled=True, preferred_setup="seated")
    assert profile.enabled is True
    assert profile.model_dump()["approved_reference"] is None

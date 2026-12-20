Debug-only replay clips for the simulator (it has no camera).

Generate locally (not committed; derived from the Penn Action research dataset):

    ml_lab/.venv/bin/python ml_lab/scripts/export_replay_asset.py

Then: flutter run --dart-define=REPLAY=squat

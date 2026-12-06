#!/usr/bin/env python3
"""Find account fields that break the current validation rules.

Run from the backend folder, against the database in DATABASE_URL:

    python scripts/audit_account_fields.py            # report only (default)
    python scripts/audit_account_fields.py --fix-profile-fields --backup audit_backup.csv

Report mode reads only. It lists:
- usernames outside the rules in app/validation.py (3-30 characters:
  letters, numbers, _ . -), including any containing HTML;
- skill_level / dominant_hand values outside the allowlists.

Usernames are never changed: they are login names, and every page now shows
them as plain text, so an old username containing HTML can't run script.
Contact those users and rename them by hand if needed.

--fix-profile-fields resets invalid skill_level to "beginner" and invalid
dominant_hand to "right", after writing every old value to the --backup CSV
(id, field, old_value) so the change can be reversed. Back up the database
first. Accounts are never deleted.
"""
import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.database import SessionLocal  # noqa: E402
from app.models.athlete import Athlete  # noqa: E402
from app.validation import DOMINANT_HANDS, SKILL_LEVELS, is_valid_username  # noqa: E402

DEFAULTS = {"skill_level": "beginner", "dominant_hand": "right"}
ALLOWED = {"skill_level": SKILL_LEVELS, "dominant_hand": DOMINANT_HANDS}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--fix-profile-fields", action="store_true",
                        help="reset invalid skill_level/dominant_hand to defaults (needs --backup)")
    parser.add_argument("--backup", help="CSV file to write old values to before fixing")
    args = parser.parse_args()
    if args.fix_profile_fields and not args.backup:
        parser.error("--fix-profile-fields requires --backup")

    db = SessionLocal()
    try:
        # Only the columns this audit needs, so it also runs on databases
        # that predate newer optional columns.
        accounts = (
            db.query(Athlete.id, Athlete.role, Athlete.username, Athlete.skill_level, Athlete.dominant_hand)
            .order_by(Athlete.id)
            .all()
        )
        bad_usernames = [a for a in accounts if not is_valid_username(a.username)]
        bad_fields = [
            (a, field, getattr(a, field))
            for a in accounts
            for field in ALLOWED
            if getattr(a, field) is not None and getattr(a, field) not in ALLOWED[field]
        ]

        print(f"Accounts checked: {len(accounts)}")
        print(f"Usernames outside the rules: {len(bad_usernames)}")
        for a in bad_usernames:
            flag = "  <-- contains HTML characters" if any(c in a.username for c in "<>\"'&") else ""
            print(f"  id={a.id} role={a.role} username={a.username!r}{flag}")
        print(f"Invalid skill_level / dominant_hand values: {len(bad_fields)}")
        for a, field, value in bad_fields:
            print(f"  id={a.id} {field}={value!r}")

        if args.fix_profile_fields and bad_fields:
            with open(args.backup, "w", newline="", encoding="utf-8") as handle:
                writer = csv.writer(handle)
                writer.writerow(["id", "field", "old_value"])
                for a, field, value in bad_fields:
                    writer.writerow([a.id, field, value])
            for a, field, _ in bad_fields:
                db.query(Athlete).filter(Athlete.id == a.id).update(
                    {getattr(Athlete, field): DEFAULTS[field]}, synchronize_session=False
                )
            db.commit()
            print(f"Reset {len(bad_fields)} value(s) to defaults; old values saved to {args.backup}")
        return 0
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())

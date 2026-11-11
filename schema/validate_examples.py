"""schema/examples의 예시 메시지를 스키마로 검증 (valid-*는 통과, invalid-*는 실패해야 함)"""
import json
import pathlib
import sys

from jsonschema import Draft202012Validator

base = pathlib.Path(__file__).parent
validator = Draft202012Validator(json.loads((base / "telemetry.v1.json").read_text(encoding="utf-8")))

ok = True
for f in sorted((base / "examples").glob("*.json")):
    errors = list(validator.iter_errors(json.loads(f.read_text(encoding="utf-8"))))
    expect_valid = f.name.startswith("valid")
    passed = (not errors) == expect_valid
    ok = ok and passed
    reason = f"  <- {errors[0].message}" if errors else ""
    print(f"{'PASS' if passed else 'FAIL'}  {f.name}{reason}")

sys.exit(0 if ok else 1)

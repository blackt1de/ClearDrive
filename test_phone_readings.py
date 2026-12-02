"""Real cars report several Mode 06 tests per monitor, and unfinished ones."""
import diagnostics
import main
from schemas import CapabilityProfile, DTCCode, Mode06Test, OBDSnapshot


def _catalyst(*tests):
    snap = OBDSnapshot(dtc_codes=[DTCCode(code="P0420", description="")], mode06=list(tests))
    return diagnostics.analyze(snap)


def _t(tid, value, passed, max_limit=None, min_limit=None):
    return Mode06Test(mid="0x21", tid=tid, name="Catalyst Monitor Bank 1", value=value,
                      max_limit=max_limit, min_limit=min_limit, passed=passed)


def _conclusions(result):
    return " ".join(f.conclusion for f in result.findings)


def test_failed_test_is_judged_against_its_own_limit():
    for order in (0, 1):
        tests = [_t("0x80", 1.34, False, max_limit=0.75), _t("0x81", 1.0, True, max_limit=900.0)]
        result = _catalyst(*(tests[::-1] if order else tests))
        assert "well past its limit" in _conclusions(result)
        assert result.derived["mode06_0x21_margin_pct_of_limit"] < -20


def test_passing_tests_stay_within_limit():
    assert "within its limit" in _conclusions(_catalyst(_t("0x80", 0.4, True, max_limit=0.75)))


def test_unfinished_test_is_not_a_pass():
    result = _catalyst(Mode06Test(mid="0x21", tid="0x80", name="Catalyst Monitor Bank 1"))
    assert "within its limit" not in _conclusions(result)
    assert any("catalyst" in a.reason for a in result.abstentions)
    result = _catalyst(_t("0x80", 5.0, None))
    assert "within its limit" not in _conclusions(result)


def test_minimum_limit_can_be_the_one_broken():
    result = _catalyst(_t("0x80", 0.2, False, max_limit=10.0, min_limit=0.5))
    assert "well past its limit" in _conclusions(result)


def test_new_request_fields_are_optional():
    assert main.InterpretRequest(client_codes=[]).client_maf_rate_gs is None
    assert main.InterpretRequest(client_codes=[]).client_is_simulated is None


def test_phone_capability_payload_is_accepted():
    CapabilityProfile(**{"protocol": "ISO 15765-4 CAN", "supported_pids": ["0104"], "unsupported_pids": [],
                         "mode06_available": True, "limitations": ["x"]})

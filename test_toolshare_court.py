
import hashlib, json, sys, types, unittest

# --- GenLayer stub -------------------------------------------------------
class UserError(Exception): pass
class _Return:
    def __init__(self, calldata): self.calldata = calldata
class _VM:
    UserError = UserError
    Return = _Return
    @staticmethod
    def run_nondet_unsafe(leader, validator):
        result = leader()
        assert validator(_Return(result)), "validator rejected leader"
        return result
class _Body:
    def __init__(self, body): self.body = body
PAGES = {}
LLM = {"verdict": "MISUSE", "share_bps": 2500, "confidence": 90,
       "evidence_ids_used": ["ev-1", "ev-2"], "rationale": "RAW NARRATIVE MUST NOT PERSIST"}
class _Web:
    @staticmethod
    def get(url): return _Body(PAGES[url])
class _Nondet:
    web = _Web()
    @staticmethod
    def exec_prompt(prompt, response_format=None):
        return dict(LLM)
class _Public:
    write = staticmethod(lambda f: f)
    view = staticmethod(lambda f: f)
class _Message:
    sender_address = "0xaaa"
class _Gl:
    Contract = object
    vm = _VM()
    nondet = _Nondet()
    public = _Public()
    message = _Message()
    message_raw = {"datetime": "2026-12-20T07:30:00Z"}
gl = _Gl()
mod = types.ModuleType("genlayer")
mod.gl = gl
mod.TreeMap = dict
mod.u256 = int
mod.Address = str
mod.__all__ = ["gl", "TreeMap", "u256", "Address"]
sys.modules["genlayer"] = mod

import toolshare_wear_or_damage_court as court

def manifest(**over):
    items = []
    for eid, role, party, url in [
        ("ev-1", "baseline", "0xaaa", "https://evidence.example.com/case-1/baseline"),
        ("ev-2", "return", "0xbbb", "https://evidence.example.com/case-1/return")]:
        body = ("photo " + role).encode()
        PAGES[url] = body
        item = {"evidence_id": eid, "role": role, "party_id": party, "case_id": "case-1",
                "amount_minor": 50000, "currency": "USD",
                "sha256": hashlib.sha256(body).hexdigest(), "canonical_url": url}
        item.update(over.get(eid, {}))
        items.append(item)
    return json.dumps(items)

def open_case(c, manifest_json=None, **kw):
    args = dict(case_id="case-1", subject_id="saw-7", subject_sha256="a" * 64,
                lender_id="0xaaa", borrower_id="0xbbb", deposit_amount_minor=50000,
                currency="USD", deposit_cap_bps=8000,
                evidence_manifest_json=manifest_json or manifest(),
                lender_claim_sha256="b" * 64, borrower_defense_sha256="c" * 64)
    args.update(kw)
    return c.open_case(**args)

class ToolShareTest(unittest.TestCase):
    def setUp(self):
        LLM["evidence_ids_used"] = ["ev-1", "ev-2"]
        self.c = court.ToolShareCourt(); self.c.cases = {}
    def test_open_and_adjudicate_minimal_record(self):
        open_case(self.c)
        decision = json.loads(self.c.adjudicate("case-1"))
        self.assertEqual(decision["verdict"], "MISUSE")
        self.assertEqual(decision["awarded_amount_minor"], 12500)
        self.assertEqual(decision["decided_at"], "2026-12-20T07:30:00Z")
        stored = self.c.get_case("case-1")
        for raw in ("RAW NARRATIVE", "rationale", "lender_claim\"", "photo baseline"):
            self.assertNotIn(raw, stored)
        self.assertIn("evidence_root", stored)
    def test_rejects_wrong_case_party_amount(self):
        for over in ({"ev-1": {"case_id": "other"}},
                     {"ev-1": {"party_id": "0xccc"}},
                     {"ev-2": {"amount_minor": 1}},
                     {"ev-2": {"currency": "EUR"}}):
            with self.assertRaises(UserError):
                open_case(self.c, manifest(**over))
    def test_rejects_duplicate_and_noncanonical(self):
        dup = json.loads(manifest()); dup[1]["evidence_id"] = "ev-1"
        with self.assertRaises(UserError): open_case(self.c, json.dumps(dup))
        for bad in ("http://evidence.example.com/x", "https://Evidence.Example.com/x",
                    "https://evidence.example.com/x#frag", "https://evidence.example.com/a/../x",
                    "https://evidence.example.com:8443/x"):
            with self.assertRaises(UserError):
                open_case(self.c, manifest(**{"ev-1": {"canonical_url": bad}}))
    def test_hash_mismatch_forces_insufficient(self):
        open_case(self.c)
        PAGES["https://evidence.example.com/case-1/return"] = b"tampered"
        decision = json.loads(self.c.adjudicate("case-1"))
        self.assertEqual(decision["verdict"], "INSUFFICIENT_EVIDENCE")
        self.assertEqual(decision["share_bps"], 0)
    def test_appeal_requires_new_bound_evidence(self):
        open_case(self.c); self.c.adjudicate("case-1")
        body = b"appeal photo"; url = "https://evidence.example.com/case-1/appeal"
        PAGES[url] = body
        item = {"evidence_id": "ev-3", "role": "appeal", "party_id": "0xbbb",
                "case_id": "case-1", "amount_minor": 50000, "currency": "USD",
                "sha256": hashlib.sha256(body).hexdigest(), "canonical_url": url}
        LLM["evidence_ids_used"] = ["ev-1", "ev-2", "ev-3"]
        decision = json.loads(self.c.appeal("case-1", json.dumps([item]), "d" * 64))
        self.assertEqual(decision["verdict"], "MISUSE")
        with self.assertRaises(UserError):
            self.c.appeal("case-1", json.dumps([item]), "d" * 64)

if __name__ == "__main__":
    unittest.main()

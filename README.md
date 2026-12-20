# ToolShare Wear-or-Damage Court

A GenLayer Intelligent Contract for peer-to-peer tool lending deposit disputes.

## Why this needs GenLayer
A deterministic contract can check that an item came back. It cannot decide whether a scratch is normal wear, was already there at handover, or is misuse — that requires reading evidence and exercising judgement. This contract puts exactly that judgement on-chain, with guardrails.

## Evidence binding (v2)
Every evidence item is declared in a manifest and bound to the case before any judgement happens:

```json
[{"evidence_id":"ev-1","role":"baseline","party_id":"0xaaa","case_id":"saw-001",
  "amount_minor":50000,"currency":"USD","sha256":"<hex sha256 of the page body>",
  "canonical_url":"https://evidence.example.com/saw-001/baseline"},
 {"evidence_id":"ev-2","role":"return","party_id":"0xbbb","case_id":"saw-001",
  "amount_minor":50000,"currency":"USD","sha256":"<hex sha256 of the page body>",
  "canonical_url":"https://evidence.example.com/saw-001/return"}]
```

- Validation requires `case_id`, both party ids, `amount_minor` and `currency` on every item, and rejects duplicates (id, hash or URL), non-canonical URLs (https only, lowercase host, default port, no credentials/fragment, normalized path, sorted query) and any item whose case, party or amount does not match the case.
- Validators fetch each canonical URL and verify `sha256(body)` equals the declared hash before the content reaches the LLM. A mismatch is unbound evidence and forces `INSUFFICIENT_EVIDENCE` with share 0.
- The manifest is committed as an `evidence_root` (sha256 of the canonical manifest plus case/amount/currency), and the verdict must cite bound `evidence_ids_used`.

## Privacy: commitments on-chain, raw text off-chain
The stored record contains only ids, party ids, amount, currency, cap, evidence commitments (id/role/party/sha256/canonical URL), claim/defense sha256 commitments and a minimal decision (verdict, share, awarded amount, cited evidence ids, evidence root, timestamp). Raw evidence, claim/defense text and LLM narrative are never stored or returned. Statements live off-chain inside the evidence bundle the parties publish; only their sha256 commitments are registered at `open_case`.

## How it works
1. `open_case(case_id, subject_id, subject_sha256, lender_id, borrower_id, deposit_amount_minor, currency, deposit_cap_bps, evidence_manifest_json, lender_claim_sha256, borrower_defense_sha256)` — only a party may open a case; baseline and return evidence roles are required.
2. `adjudicate(case_id)` — validators fetch and hash-verify the bound evidence; an LLM applies the published five-step rubric (pre-existing, normal wear, misuse, missing accessory, insufficient evidence) and returns only verdict/share/confidence/cited evidence ids. The leader result is accepted only if an independent validator run reaches the same verdict with a lender share within 1200 bps and the same evidence root.
3. `appeal(case_id, appeal_evidence_manifest_json, grounds_sha256)` — either party may appeal once, only with new bound evidence (new id, hash and URL); the case is re-judged and becomes final.
4. `get_case` / `get_case_count` — public reads of the minimal commitment record.

## Guardrails
- Lender share is clamped deterministically to the cap both parties agreed; awarded amount is computed in deterministic code.
- NORMAL_WEAR and PRE_EXISTING force the share to 0.
- INSUFFICIENT_EVIDENCE caps the share at 1000 bps — uncertainty is priced, not rewarded.
- Evidence pages are untrusted data; embedded instructions must be ignored, and evidence that does not match the case/party/amount must be disregarded.
- Equivalence is checked on the decision that moves money (verdict + share tolerance + evidence root), never on narrative wording.

## Example scenario
A circular saw returns with a chipped guard. Baseline evidence shows the guard intact; return evidence shows fresh damage. Expected verdict: MISUSE, with a share proportional to a replacement guard. If the chip is visible in the baseline evidence instead: PRE_EXISTING, share 0. If either page was swapped after registration, its hash no longer matches and the verdict is INSUFFICIENT_EVIDENCE.

## Tests
`python3 -m unittest -v test_toolshare_court` — covers manifest binding (wrong case/party/amount rejected), duplicate and non-canonical URL rejection, hash-mismatch forcing INSUFFICIENT_EVIDENCE, appeal requiring new bound evidence, and the stored record containing no raw evidence or LLM narrative.

## Status
v2 written for the GenLayer Builders program, December 2026, addressing the v1 review feedback on evidence binding and on-chain raw text. Uses the current `py-genlayer` runner pinned in the file header, `gl.nondet.web.get`, `gl.nondet.exec_prompt` and `gl.vm.run_nondet_unsafe` with a custom validator function. Not yet redeployed or resubmitted.

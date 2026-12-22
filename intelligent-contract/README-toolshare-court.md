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
2. `adjudicate(case_id)` — validators fetch and hash-verify the bound evidence; an LLM applies the published five-step rubric (pre-existing, normal wear, misuse, missing accessory, insufficient evidence) and returns only a categorical verdict and award band (NONE, QUARTER_CAP, HALF_CAP, FULL_CAP) plus cited evidence ids, never a numeric share or confidence. The leader result is accepted only if an independent validator run matches verdict, band and cited evidence exactly, with the same evidence root. There is no tolerance window.
3. `appeal(case_id, appeal_evidence_manifest_json, grounds_sha256)` — either party may appeal once, only with new bound evidence (new id, hash and URL); the case is re-judged and becomes final.
4. `get_case` / `get_case_count` — public reads of the minimal commitment record.

## Guardrails
- The accepted decision is parsed and validated before anything is saved: a lender share outside `0..cap_bps` (the cap both parties agreed) is **rejected, never clamped** down to the cap. Clamping would let comparative consensus accept a raw share above the cap and silently rewrite it, hiding validator disagreement. The same check runs on the leader's calldata in the validator function, so an above-cap leader result cannot pass, and a rejected decision leaves the case open with nothing stored. The saved share is derived deterministically as the band fraction of the stored cap, so it lies in 0..cap by construction; any legacy numeric share outside 0..cap_bps in a raw decision is rejected before saving. Awarded amount is computed in deterministic code from that derived share.
- NORMAL_WEAR, PRE_EXISTING and INSUFFICIENT_EVIDENCE must carry band NONE; MISUSE and MISSING_ACCESSORY must carry a nonzero band. An inconsistent verdict/band pair is rejected, not rewritten.
- Evidence pages are untrusted data; embedded instructions must be ignored, and evidence that does not match the case/party/amount must be disregarded.
- Equivalence is exact on the decision that moves money (verdict + award band + cited evidence + evidence root), never on narrative wording.

## Example scenario
A circular saw returns with a chipped guard. Baseline evidence shows the guard intact; return evidence shows fresh damage. Expected verdict: MISUSE, with a band proportional to a replacement guard cost. If the chip is visible in the baseline evidence instead: PRE_EXISTING, band NONE. If either page was swapped after registration, its hash no longer matches and the verdict is INSUFFICIENT_EVIDENCE.

## Tests
`python3 -m unittest -v test_toolshare_court` — covers manifest binding (wrong case/party/amount rejected), duplicate and non-canonical URL rejection, hash-mismatch forcing INSUFFICIENT_EVIDENCE, appeal requiring new bound evidence, the stored record containing no raw evidence or LLM narrative, and cap validation: a legacy numeric share above the cap (or negative, boolean, or fractional) is rejected with the case left open and no decision saved, FULL_CAP derives exactly the cap, and band boundaries are checked for odd caps 1, 3, 9999 and 10000.

## Status
v2 written for the GenLayer Builders program, December 2026, addressing the v1 review feedback on evidence binding and on-chain raw text. A further revision addresses steward feedback that comparative consensus could accept a lender share above the stored cap: the decision is now categorical (verdict plus award band as a fraction of cap, exact validator match, no numeric share or confidence), and any legacy numeric share outside `0..cap_bps` is rejected before saving instead of being clamped. Uses the current `py-genlayer` runner pinned in the file header, `gl.nondet.web.get`, `gl.nondet.exec_prompt` and `gl.vm.run_nondet_unsafe` with a custom validator function. Not yet redeployed or resubmitted.

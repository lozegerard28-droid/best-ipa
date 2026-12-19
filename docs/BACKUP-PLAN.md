# T21 — Backup + non-GitHub hosting PLAN (nothing executed yet, nothing deleted — D4)

Goal: after this plan executes, deleting the GitHub account would NOT break distribution (downloads, retention, updates) — then only the owner decides (D4).

## Inventory to protect
1. Repos: `best-ipa` (public), `notes_app` (private, source of truth + CI), `martinberranger8-eng/Note-s` (mirror). Mirror = `git bundle` files or a second remote.
2. Release assets (user-facing, served via the portal worker): notes_app releases 2.4.9, 2.4.9-beta.1, 2.5.0-beta.1, 2.5.0-beta.2, 2.5.1, 2.5.2 (27,494,416 B), 2.5.3 (27,506,770 B), 2.5.4 (27,682,026 B) + future 2.5.5+. Verify each by API (size + sha) before copying.
3. Distribution config: `distribution/_worker.js` (versioned d36c167), `apps.json` x2 (to be copied INTO the repo), deploy script (no secrets; to be copied into the repo).
4. best-ipa artifacts (test builds, expiring) — nice-to-have, not user-facing.

## Hosting strategy (Cloudflare-first; Dropbox ONLY with the owner's explicit green light)
- Cloudflare R2 bucket on the existing account (needs a token with R2 edit — owner decision) OR Pages/Workers assets. Worker `RELEASE_FILES` rewritten to the new URLs (zero GitHub trace preserved); E2E retention re-run green; only then does GitHub become non-critical for downloads.
- CI can keep building on GitHub; if the account dies later, only new builds stop — downloads keep working.

## Steps (in order, each with evidence)
1. Snapshot config into the repo (worker already done; add apps.json x2 + deploy script copy).
2. Verify + list every release asset (API: exact size + sha256 per asset) -> `docs/BACKUP-ASSETS.md`.
3. Owner decides the host: R2 (token) / Pages assets / Dropbox (explicit green light required).
4. Upload assets (streamed through /tmp only — workspace cap ~128 MB), switch worker URLs, deploy both Pages projects, E2E retention green (all IPAs 200 with exact sizes from the new host).
5. Mirror repos: `git bundle` every branch/tag into files given to the owner (or a second private remote the owner names).
6. Report to the Mediator; only the owner then decides about the account (D4).

## Constraints
- Secrets stay in env only; nothing about tokens in files/commits.
- No deletion of anything before the owner says so, after steps 1-6 are verified.

## O5 dependency check (P26) — DONE 2026-12-19
The portal `_worker.js` fetches GitHub release asset URLs SERVER-SIDE with no auth: it depends on `notes_app` staying PUBLIC. Making `notes_app` private today would break ALL downloads (worker gets 404). Conclusion: **any visibility change must come AFTER T21 (assets moved to Cloudflare hosting) and a worker switch** — recorded for the owner on issue #1.
Status: waiting O2 (owner: R2 token or alternative) — nothing migrated until then (D4/O2).

- [2026-12-19 10:40 UTC] **T21 prerequisite check (A-side): the Cloudflare API token on record is INVALID** (`/user/tokens/verify` -> error 1000 "Invalid API Token", likely revoked together with the GitHub account this evening). Consequence: T21 needs either (a) a fresh, R2-scoped Cloudflare token from the owner (O2), or (b) the owner's EXPLICIT green light for Dropbox as the alternative host. Nothing was migrated, nothing was deleted, nothing is published — read-only verify call only.

- [2026-12-19 10:55 UTC] **CORRECTION (A): the Cloudflare token on record IS VALID** — status ACTIVE via the account-scoped verify endpoint (`/accounts/{id}/tokens/verify`). The earlier "Invalid API Token" note was an artifact of using the user-scoped endpoint on an account token. Proven in production: the 2.5.5 source deploy succeeded with it. O2 (fresh R2-scoped token) is now OPTIONAL for T21, not a blocker.

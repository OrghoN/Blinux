# Fixes log: step 7b's secrets

- **2026-12-14.** [`R2_SECRET_ACCESS_KEY` wasn't saved](r2-secrets-failure.md) by `gh`'s interactive prompt. Steps 7b and 7d of `docs/next-steps.md` and `docs/next-steps.sh` now read each value with `read -rs`, print its length (32 for the Access Key ID, 64 for the Secret Access Key), and pipe it to `gh secret set`. Claude checked the pattern in zsh, with gh 2.106.0, by setting a throwaway secret in the `r2-guard` environment and deleting it. Step 8 also prints the keys' lengths.

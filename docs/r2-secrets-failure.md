# Step 7b: the Secret Access Key didn't save

Written 2026-12-14.

## What happened

In step 7b you ran the two `gh secret set` lines, each of which opens `gh`'s own hidden prompt for a value. The secret wouldn't go in. `logs/07-secrets.log`, at 10:24, lists `R2_ACCESS_KEY_ID`, set at 16:23 UTC (10:23 your time), but no `R2_SECRET_ACCESS_KEY`. So the first prompt took a value, and the second never did.

## Why

`gh secret set NAME`, with no value given, asks for it in an interactive prompt that hides what you type. Pasting into that kind of prompt is known to fail in some terminals, depending on how the terminal sends pasted text. Claude couldn't see your terminal, so this is the likely cause, not a certain one. `R2_ACCESS_KEY_ID` may hold the right value or a partial one: nothing shows a secret's value once it's stored, so 7b now sets both again.

## The fix

The steps no longer use `gh`'s prompt. `read -rs` reads each pasted key into the shell without showing it, prints its length to show the paste arrived, and `printf %s "$KEY" | gh secret set …` passes it to `gh` on standard input, which `gh` reads instead of prompting. The same change is in step 7d, for the guard's token. See [the fixes log](r2-secrets-fixes-log.md).

---
name: release-notes
description: Publish curated release notes for an existing Space-Clean `V<version>` tag, including format, `gh release edit`, contributor thanks, and reactions. Use only when explicitly asked to edit or publish Space-Clean release notes. Not for release readiness, tagging, or code review.
metadata:
  internal: true
---

# Space-Clean release notes

This skill drives the curated-notes step that runs **after** `release.yml` has finished. The workflow creates the GitHub Release with assets but with `generate_release_notes: false`, so notes must be added in a follow-up `gh release edit` (never `gh release create`, the release already exists, and `create` will conflict).

## Inputs to gather

Before drafting, confirm:

1. **Version**. Capital `V`, e.g. `V1.38.0`. Lowercase `v` does not trigger the workflow and may indicate a botched tag.
2. **CodeName**. Every release title, including prereleases, needs a short codename after its tag. Include a proposed name in the review draft when none was provided; use the approved name when publishing. Append an emoji only when the maintainer requests one.
3. **Release commit range**. `git log <previous-tag>..V<version> --oneline` gives the raw material.
4. **User-visible behavior changes**. Scan the full commit message bodies (not just subjects) for narrowed detection, removed features, or controlled regressions. These belong in notes even when they are not bug-fix-shaped, because users will encounter the changed boundary in production.
5. **Issue reporters and PR contributors in this cycle**. Derive them from what the release actually contains, never from a date window of closed issues: `git log --format='%an' <prev>..<tag>` for contributors, and the issue numbers the range's own commit messages cite for reporters, checking each is `state_reason: completed` and was fixed here rather than merely referenced as background. A closing window silently pulls in `not_planned` issues and everything the PREVIOUS release fixed, which is how V1.55.0 nearly shipped 30 names where 8 were real. Keep it short, for example `Issue reporters and PR contributors this cycle: @a · @b.` Exclude `tw93`, `youxi798` and bots.
6. **Verify release exists**. `gh release view V<version> --repo engpaulopeixoto/Space-Clean --json id,name` should return non-empty. If it doesn't, the workflow hasn't finished, wait, don't `gh release create`.

## Pre-flight (published-tag evidence)

Use the target tag's exact commit and the completed checks and public-asset evidence from [release-flow](../release-flow/SKILL.md). Reuse that evidence when it still matches the immutable tag; rerun only a missing or failed gate. A build of a newer working tree does not verify the release being described. The full build, test, asset, and script-update gates stay owned by `release-flow` rather than a second checklist here.

If evidence is missing, complete the applicable release-flow gate before publishing notes. Keep draft work read-only; an existing release object alone is not proof its assets or upgrade path passed.

## Format

Strictly follow the current compact release shape. Read the previous published stable release before the target tag as the live format reference. Exclude the candidate release: the workflow may already have made it the latest release with an empty body. Resolve the previous tag first, then read it with `gh release view <previous-tag> --repo engpaulopeixoto/Space-Clean --json tagName,body`.

Structure:

```
<div align="center">
  <h1 style="margin: 12px 0 6px;">Space-Clean</h1>
  <p><em>Deep clean and optimize your Mac.</em></p>
</div>

### Changelog

1. <English headline>: <one-sentence English elaboration>.
2. ...

### Thanks

Issue reporters and PR contributors this cycle: @handle1 · @handle2.
```

No `---` separators between sections, and no trailing repository link; the published pages end on the Thanks line.

### Format rules (all are documented bugs that have shipped before)

- **Body h1 is just `Space-Clean`**. Version, codename, and emoji live only in the `--title` argument (`V<version> <CodeName>`); repeating them in the body header is redundant and has been explicitly rejected before.
- **No em dash anywhere**. Use commas, periods, colons or semicolons. Parentheses are not a substitute: supplementary remarks become their own clause or sentence.
- **No sponsor list by default**. The current public release style thanks issue reporters and PR contributors for this cycle only.
- **No emoji except the version emoji in the release title**. Body section headers stay plain, including `### Thanks` (the old `Thanks 💖` header is gone from the published pages).
- **No inline PR refs, no inline `@handle` thanks**. PRs and people belong in the dedicated Thanks block only.
- **Item lead-ins use plain text, not bold.**
- **Neutral written register.** A headline is a noun phrase or a plain statement of the result (`sc purge` protects projects in use, Uninstall preserves more user data, Multi-word search, Other fixes), and the sentence names what changed with verbs such as preserves, no longer lists or removes, is refused with the reason. No chat phrasing: upstream drafts that read "Typing your password early is fine" and "Small fixes" were called not professional enough (2026-11-10). Written does not mean bureaucratic: still one sentence per item and the change the user sees.
- **Order items by user-perceived impact, not commit chronology**. Headline change first; internal safety hardening, performance, and bug fixes follow.
- **Do not describe overview icons that no longer exist**. Analyze overview rows are text-only because emoji width and baselines vary across terminals. If icons return later, they must not imply that user data such as iOS Backups, Xcode Archives, or Old Downloads is safe to delete.
- **Verify every command mentioned in the notes actually exists in HEAD**. The deleted `sc check` / `sc doctor` commands nearly shipped in notes as a "feature" after they were removed.
- **An incident or troubleshooting note is one sentence of symptom plus one command**. No cause taxonomy, no command per branch; the user needs the one line that gets them unstuck.

## Publish

Once the user approves the draft:

```bash
gh release edit V<version> --repo engpaulopeixoto/Space-Clean \
  --title "V<version> <CodeName>" \
  --notes-file <path-to-draft>
```

Then add the six reactions (`+1`, `laugh`, `hooray`, `heart`, `rocket`, `eyes`) with the helper next to this SKILL.md, not the repo-root `scripts/`: `bash "$(dirname <this SKILL.md>)/scripts/post-reactions.sh" V<version>`.

## After publish

- `gh release view V<version> --repo engpaulopeixoto/Space-Clean --web` (open in browser) so the user can eyeball it.
- The Homebrew Core PR is workflow-driven, and that job is turned off in `release.yml`, so no PR opens; do not open one by hand.

## When NOT to act

This skill is user-invocable only. It must not run unprompted:

- If the user mentions release notes in passing, draft only; do not call `gh release edit`.
- If the user has not given an explicit "publish" / "提交" signal, stop after the draft.

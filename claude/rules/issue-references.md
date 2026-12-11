# Issue and Pull Request References — Always the Full Form

Name every issue and pull request as `owner/repo#N`: `artyomsv/code-spire#537`, `stukans/monorepo#1912`.
Never a bare `#N`, and never `repo #N`. This holds **inside the same repository too**.

Applies to commit messages, pull request titles and descriptions, issue text, review comments, release
notes, and any text posted to GitHub.

```text
# BAD — in a stukans/monorepo PR, these link to monorepo's own #534 and #537
0.2.10 holds code-spire #534 and #537.
Part of #391

# GOOD — the same link from any repository
0.2.10 holds artyomsv/code-spire#534 and artyomsv/code-spire#537.
Part of artyomsv/code-spire#391
```

Why: GitHub links a bare `#N` to the current repository's item. A spired version-bump PR in
stukans/monorepo named code-spire PRs as `#534`–`#537`; GitHub linked monorepo's unrelated issues, and the
code reviewer fetched them as the PR's context (2026-12-11). The full form is never wrong, so it is the
only form, and nobody has to decide which repository a number belongs to.

## Enforced

The PreToolUse hook `~/.claude/hooks/require-full-issue-refs.mjs` refuses `git commit`,
`gh pr create|edit|comment|review`, `gh issue create|edit|comment` and `gh release create|edit` when their
text, or a file given with `--body-file`/`-F`/`--file`/`--notes-file`, holds a bare `#N`.

- Text in backticks and fenced code blocks is not checked: quote a literal `#N` there.
- A number that is not a reference ("step #2") is refused too. Rewrite it ("step 2").
- GitHub's own `(#N)` suffix on a squash-merge title is written by GitHub, not checked.

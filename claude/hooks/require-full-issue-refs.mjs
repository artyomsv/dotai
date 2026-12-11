#!/usr/bin/env node
// PreToolUse (Bash, PowerShell): refuse a commit message, PR text, issue text or comment that names an issue or
// pull request as a bare "#123". Write the full "owner/repo#123" instead, even inside that same repository.
//
// Why: a bare "#534" links to the CURRENT repository's #534. A spired version-bump PR in stukans/monorepo
// named code-spire PRs as "#534".."#537"; GitHub linked monorepo's own issues, and the reviewer fetched those
// unrelated issues as the PR's context (2026-12-11). The full form links to the right item in every repository.
//
// Checked: the command text of `git commit`, `gh pr create|edit|comment|review`, `gh issue create|edit|comment`
// and `gh release create|edit`, plus any file given to --body-file / -F / --file / --notes-file. Text in
// backticks and fenced code blocks is skipped. Anything else passes.
import fs from 'node:fs';

const WRITES = [
  /\bgit\s+(?:-[Cc]\s+\S+\s+|-\S+\s+)*commit\b/,
  /\bgh\s+pr\s+(?:create|edit|comment|review)\b/,
  /\bgh\s+issue\s+(?:create|edit|comment)\b/,
  /\bgh\s+release\s+(?:create|edit)\b/,
];
const FILE_FLAGS = /(?:--body-file|--notes-file|--file|-F)[=\s]+(?:"([^"]+)"|'([^']+)'|(\S+))/g;
// "#123" not preceded by a word character, "/", "&" or "-": "owner/repo#123", "&#123;" and "a-#1" pass.
const BARE_REF = /(?<![\w\/&#-])#(\d+)\b/g;

function readInput() {
  try {
    return JSON.parse(fs.readFileSync(0, 'utf8'));
  } catch {
    return null;
  }
}

function withoutCode(text) {
  return text.replace(/```[\s\S]*?```/g, ' ').replace(/`[^`\n]*`/g, ' ');
}

function attachedFiles(command) {
  const texts = [];
  for (const match of command.matchAll(FILE_FLAGS)) {
    const path = match[1] ?? match[2] ?? match[3];
    if (!path || path === '-') continue;
    try {
      texts.push(fs.readFileSync(path, 'utf8'));
    } catch {
      // A path the hook cannot read (relative to another directory, or not yet written) is not checked.
    }
  }
  return texts;
}

function deny(refs) {
  const list = [...new Set(refs)].slice(0, 10).join(', ');
  const reason = `Bare issue or PR reference ${list}. Write the full form owner/repo#N (for example `
    + `artyomsv/code-spire#537 or stukans/monorepo#1912), even inside the same repository: a bare #N links to `
    + `the current repository's item. Text in backticks is not checked. See ~/.claude/rules/issue-references.md.`;
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'deny', permissionDecisionReason: reason },
  }) + '\n');
}

const input = readInput();
const command = input?.tool_input?.command;
if (typeof command !== 'string' || !WRITES.some(pattern => pattern.test(command))) process.exit(0);

const refs = [];
for (const text of [command, ...attachedFiles(command)]) {
  for (const match of withoutCode(text).matchAll(BARE_REF)) refs.push(match[0]);
}
if (refs.length > 0) deny(refs);
process.exit(0);

# 0021 — Box statusline tags on a second line

**Status:** approved

## Purpose

The box statusline puts the yellow `docker:<flags>` tag and the red `token-dead:<flags>` tag in front of the host statusline, so a box with many opt-ins fills more than half the screen. Changes the tag placement set by 0001. The owner chose two lines: the host statusline first, the tags on a line of their own below it, only when a tag is set. Requested by the host control session, 2026-12-02.

## Requirements

- REQ-1: When at least one tag is set, the box statusline SHALL print the host statusline's output unchanged as its first line and the tags on a second line, `docker:` before `token-dead:`.
- REQ-2: The tags SHALL keep their colours (yellow `docker:`, red `token-dead:`), and the second line SHALL end without a trailing space or a trailing newline.
- REQ-3: When no tag is set, the box statusline SHALL print exactly the host statusline's output, on one line.
- REQ-4: When the host statusline prints nothing and a tag is set, the box statusline SHALL print only the tag line, with no empty line before it.
- REQ-5: The host statusline script SHALL NOT change.

## Scenarios

### Scenario: Box with opt-ins and a dead token
- **Given** a box launched with `--ado --jira --sonar`, and the token probe rejected the Sonar token
- **When** Claude Code renders the statusline
- **Then** line 1 is the host statusline (`sbp.ct | Opus 5.5·high | ct | ctx …`) and line 2 is `docker:ado,jira,sonar,…` in yellow followed by `token-dead:sonar` in red

### Scenario: Plain run, no tags
- **Given** the wrapper runs with neither tag variable set
- **When** Claude Code renders the statusline
- **Then** it shows the host statusline alone, one line, byte for byte

### Scenario: Only a dead token
- **Given** no opt-in tag but a rejected token
- **When** the statusline renders
- **Then** line 2 holds only the red `token-dead:` tag

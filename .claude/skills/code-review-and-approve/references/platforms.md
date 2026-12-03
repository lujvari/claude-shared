# Platform commands

Read only the section for the platform you're on. Write JSON payloads to a temp file and pass the file
(`--input` / `--in-file`) rather than inlining them in the command — quoting differs between bash and
PowerShell, and review bodies are full of characters both of them care about.

## GitHub (`gh`)

Metadata:

```bash
gh pr view <n> --json number,url,headRefOid,baseRefName,author
gh api user --jq .login
```

Fresh base, and the changed-file list from the platform (a rename lists both paths):

```bash
git fetch origin <baseRefName> "refs/pull/<n>/head"
gh api "repos/{owner}/{repo}/pulls/<n>/files" --paginate --jq '.[] | .filename, (.previous_filename // empty)'
```

Diff, to decide which lines can take an inline comment (new-side lines inside each `@@ ... +c,d @@` hunk,
i.e. `c` to `c+d-1`):

```bash
gh pr diff <n>
```

Post everything — summary, inline comments and the verdict — as **one review**:

```bash
gh api -X POST "repos/{owner}/{repo}/pulls/<n>/reviews" --input review.json
```

```json
{
  "commit_id": "<head SHA from step 1>",
  "event": "APPROVE",
  "body": "<summary comment>",
  "comments": [
    { "path": "src/app.py", "line": 42, "side": "RIGHT", "body": "<finding comment>" }
  ]
}
```

Use `"event": "COMMENT"` when not approving. Pinning `commit_id` means GitHub rejects the review if the
head moved. A `422` usually means one inline position is outside the diff — the whole review fails, so
move that finding into `body` and resend.

Existing comments, for duplicate detection:

```bash
gh api "repos/{owner}/{repo}/pulls/<n>/comments" --paginate --jq '.[] | {path, line, body}'
```

## GitLab (`glab`)

Metadata (`diff_refs` holds the three SHAs inline comments need; `sha` is the head):

```bash
glab mr view <iid> -F json     # .sha, .target_branch, .author.username, .web_url, .diff_refs
glab api user                  # .username
glab mr diff <iid>
```

Fresh base, and the changed-file list from the platform (`.old_path` and `.new_path` of every
entry, so a rename lists both):

```bash
git fetch origin <target_branch> "refs/merge-requests/<iid>/head"
glab api "projects/:id/merge_requests/<iid>/diffs" --paginate
```

Inline comment — one discussion per critical or major finding:

```bash
glab api -X POST "projects/:id/merge_requests/<iid>/discussions" \
  -f "body=<finding comment>" \
  -f "position[position_type]=text" \
  -f "position[base_sha]=<diff_refs.base_sha>" \
  -f "position[start_sha]=<diff_refs.start_sha>" \
  -f "position[head_sha]=<diff_refs.head_sha>" \
  -f "position[old_path]=<path>" \
  -f "position[new_path]=<path>" \
  -f "position[new_line]=<line>"
```

`new_line` alone fits an added line. For an unchanged context line GitLab also wants `position[old_line]`
(the same line's number on the old side, read off the hunk header). If the call returns 400, post the
finding in the summary instead.

Summary and approval:

```bash
glab mr note <iid> -m "<summary comment>"
glab mr approve <iid> --sha <head SHA from step 1>
```

`--sha` makes GitLab refuse the approval if the head moved.

Existing discussions, for duplicate detection:

```bash
glab api "projects/:id/merge_requests/<iid>/discussions" --paginate
```

## Azure DevOps (`az repos`)

Metadata:

```bash
az repos pr show --id <n> \
  --query "{head:lastMergeSourceCommit.commitId, base:lastMergeTargetCommit.commitId, source:sourceRefName, target:targetRefName, author:createdBy.uniqueName, repo:repository.id, project:repository.project.name}"
az account show --query user.name -o tsv
```

Fresh base (`source` and `target` come back as `refs/heads/<name>`; fetch them by that name).
There is no API call here for the file list; take it from git, between the two commits the PR
itself reports:

```bash
git fetch origin <target-branch> <source-branch>
git diff --name-only --no-renames <base>...<head>   # a rename lists both paths
```

The same fetch gives the changed lines for inline positions:
`git diff origin/<target>...origin/<source>`.

Inline and summary comments are both threads:

```bash
az devops invoke --area git --resource pullRequestThreads \
  --route-parameters project=<project> repositoryId=<repo> pullRequestId=<n> \
  --http-method POST --api-version 7.1 --in-file thread.json
```

```json
{
  "comments": [{ "parentCommentId": 0, "content": "<finding comment>", "commentType": 1 }],
  "status": "active",
  "threadContext": {
    "filePath": "/src/app.py",
    "rightFileStart": { "line": 42, "offset": 1 },
    "rightFileEnd":   { "line": 42, "offset": 1 }
  }
}
```

`filePath` needs the leading `/`. Drop `threadContext` for the summary thread.

Approval — re-check the head SHA with `az repos pr show` first, since `set-vote` has no SHA guard:

```bash
az repos pr set-vote --id <n> --vote approve
```

Existing threads, for duplicate detection: the same `az devops invoke` with `--http-method GET` and no
`--in-file`.

# Claude on GitHub

`.github/workflows/claude.yml` runs the official [anthropics/claude-code-action](https://github.com/anthropics/claude-code-action) when the repository owner asks for it.

## Set up

1. The workflow must be on the default branch (`main`). GitHub ignores comment and manual triggers for workflows that exist only on other branches.
2. Install the [Claude GitHub App](https://github.com/apps/claude) on this repository.
3. Under **Settings > Secrets and variables > Actions > New repository secret**, add **one** of:
   - `ANTHROPIC_API_KEY`: a key from the Claude Console, billed per use.
   - `CLAUDE_CODE_OAUTH_TOKEN`: made with `claude setup-token`, uses a Claude subscription.

Never put either value in a file, issue or comment.

## Use

- Comment `@claude fix the failing test` on an issue or pull request.
- Open an issue that mentions `@claude`.
- **Actions > Claude Code > Run workflow**, and type the task.

Claude works on its own branch and never merges by itself.

## Limits

| Limit | Value |
| --- | --- |
| Who can start it | Only the repository owner |
| Steps per run | 40, at most 80 (`max_turns`) |
| Spending per run | $5, changed with the repository variable `CLAUDE_MAX_BUDGET_USD` |
| Time per run | 45 minutes |
| Runs at once | One per issue or pull request |
| Schedule | None. A run never starts another run |

For a limit across all runs, set one in the Claude Console.

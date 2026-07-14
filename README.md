# awsf

> Fuzzy AWS helpers for CloudWatch, SQS, and S3. `aws` + `fzf`.

`awsf` wraps the AWS CLI calls you make while debugging - reading CloudWatch logs, searching them, peeking at SQS messages, and browsing S3 - in an [fzf](https://github.com/junegunn/fzf) picker with live previews. No console tabs, no copy-pasting log group names or queue URLs.

Everything runs against whatever AWS profile/region your shell is currently configured for.

## Demo

```
$ cwlogs
┌ CLOUDWATCH LOG GROUPS ──────────┬ recent streams ─────────────┐
│ > /ecs/api                      │ [2026-07-14 12:03:11] api/1 │
│   /ecs/worker                   │ [2026-07-14 11:58:02] api/2 │
│   /aws/lambda/thumbnailer       │                             │
└─────────────────────────────────┴─────────────────────────────┘
# pick a group -> pick a stream -> events open in bat
```

## Install

```sh
git clone https://github.com/arxhive/awsf.git ~/src/awsf
~/src/awsf/install.sh
source ~/.zshrc
```

The installer appends a single `source` line to `~/.zshrc` that points at the cloned `awsf.zsh`, so `git pull` keeps you up to date. To uninstall, delete the `# >>> awsf >>>` block from `~/.zshrc`.

## Dependencies

| Tool | Purpose | Install |
|------|---------|---------|
| [awscli v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) | AWS access | `brew install awscli` |
| [fzf](https://github.com/junegunn/fzf) | fuzzy picker | `brew install fzf` |
| [jq](https://jqlang.github.io/jq/) | JSON parsing/formatting | `brew install jq` |
| [bat](https://github.com/sharkdp/bat) | paged, highlighted output | `brew install bat` |

Authenticate however you normally do (`aws sso login`, `AWS_PROFILE=...`, env credentials). `awsf` inherits your current session.

## Commands

| Command | What it does |
|---------|--------------|
| `cwlogs [query]` | Browse CloudWatch **log groups -> streams -> events**. Group list previews the newest streams; events open in `bat`. `CTRL-R` steps back up a level. |
| `cwsearch [query]` | Pick a log group, type a filter pattern, and search across **all** its streams at once. Results are fzf-searchable with a JSON preview. |
| `sqs` | Browse SQS queues (preview shows queue depth), then **peek at in-flight messages without consuming them** (uses a 30s visibility timeout). |
| `s3 [uri]` | Browse buckets and prefixes like a file tree. Selecting a file downloads it to `/tmp` and opens it with your OS default app. |

The optional `[query]` pre-seeds the fzf search box.

## Usage examples

Jump straight to log groups matching `api` and drill in:

```sh
cwlogs api
```

Search a log group for errors across every stream:

```sh
cwsearch
# pick group, then type:  ERROR
# or a structured filter:  { $.level = "error" }
```

Peek at what is sitting in a queue right now:

```sh
sqs
```

Browse S3 by path, or start from a known location:

```sh
s3                          # pick a bucket, navigate
s3 my-bucket/logs/2026/     # jump straight into a prefix
s3 s3://my-bucket/data.json # jump straight to a file
```

## Notes

- `sqs` uses `receive-message` with a visibility timeout, so peeked messages briefly disappear for other consumers and then reappear. It does **not** delete anything.
- File opening uses `open` on macOS and `xdg-open` on Linux.

## License

MIT - see [LICENSE](LICENSE).

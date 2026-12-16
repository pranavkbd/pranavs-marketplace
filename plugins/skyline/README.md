# skyline

A cost chart for each message, and it goes **below your existing status line**. It does not
replace it: your model, branch, context and rate limits stay on top, and skyline adds a stacked bar
chart of what each message cost, one "building" per message.

```
your status line (model, branch, context, limits …)

  10¢                                                                        ■ output         0.4% · $0.71
                                                                             ■ new input      1.5% · $1.12
                ▐████████                                     ▐███████████   ■ re-read       98.1% · $1.82
   5¢         ▐ ▐████████        ▐█████    ▐████▐█████████████▐███████████▐    total         9.3M · $3.65
      ▐███████▐▐▐████████▐████▐██▐█████▐███▐████▐█████████████▐███████████▐
      ▐███████▐▐▐████████▐████▐██▐█████▐███▐████▐█████████████▐███████████▐  re-read now 3.4¢ per call
      ┬───────┬──────────┬─────────────┬────────┬─────────────┬────────────  last 12 of 14 messages · 77 calls
      2.1M    2.6M       4.0M          5.3M     6.2M          7.9M
```

- **Chart:** one bar per message you sent. Width is the number of model calls it took (one column
  per call). Height is the average cost per call at API prices for the model that ran it, stacked
  as re-read (teal), new input (amber) and output (red).
- **Legend:** each layer's share of the session's tokens and its cost, then the total tokens and cost.
- **X-axis:** the running total of tokens used in the session, marked with a notch under the message it starts at.
- **Re-read now:** on the row above the message count, what the last call's re-read cost, so what each call costs just to re-read your context right now.

Every call re-reads the whole conversation, so a long session gets more expensive per message as
it grows. Costs are API list prices, not what a Pro or Max plan counts against its limits: that
formula is not published.

Needs `jq`. Subagent usage is not counted.

## Install

```
/plugin install skyline@pranavs-marketplace
/skyline:install
```

`/skyline:install` copies `skyline.sh` to `~/.claude/skyline-statusline.sh` and adds it under the
status line you already have: it writes `~/.claude/statusline-stack.sh`, which runs your status
line first and skyline below it, and points `statusLine` in `~/.claude/settings.json` at that.
If you have no status line yet, skyline is used on its own. Plugins can't set `statusLine`
themselves, so this step is needed.

## Settings

Set these in the `env` section of `~/.claude/settings.json`:

| Variable | Default | Effect |
|---|---|---|
| `STATUSLINE_CHART_WIDTH` | terminal width − 80 (min 20) | Maximum chart width in calls; older messages scroll off |
| `STATUSLINE_CHART_ROWS` | `6` | Chart height in rows |

If you see thin dark lines between chart rows, set your terminal's line height to 1.0.

How it works, and the pitfalls it avoids, are in [SPEC.md](SPEC.md).

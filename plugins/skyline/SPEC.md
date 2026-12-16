# Skyline spec

How the skyline status line works. Skyline is meant to sit below another status line (model,
branch, context, rate limits), not to replace it, so it draws no context bar of its own. The implementation is [`skyline.sh`](skyline.sh) (bash, jq,
awk). It has been tested on macOS (Apple Terminal, Claude Code 2.1.x).

## What it looks like

On screen, `■ output` and the top of each bar are red, `■ new input` is amber, and `■ re-read`
and the bottom of each bar are teal.

```
  10¢                                                                        ■ output         0.4% · $0.71
                                                                             ■ new input      1.5% · $1.12
                ▐████████                                     ▐███████████   ■ re-read       98.1% · $1.82
   5¢         ▐ ▐████████        ▐█████    ▐████▐█████████████▐███████████▐    total         9.3M · $3.65
      ▐███████▐▐▐████████▐████▐██▐█████▐███▐████▐█████████████▐███████████▐
      ▐███████▐▐▐████████▐████▐██▐█████▐███▐████▐█████████████▐███████████▐  re-read now 3.4¢ per call
      ┬───────┬──────────┬─────────────┬────────┬─────────────┬────────────  last 12 of 14 messages · 77 calls
      2.1M    2.6M       4.0M          5.3M     6.2M          7.9M
```

- **The chart:** one bar per message the user sent. A bar's **width** is the number of model calls
  that message took (one column per call). Its **height** is the average API cost per call, priced
  at each call's own model, stacked bottom to top as re-read, new input, then output. Each bar
  starts with a thin gap.
- **The legend** to the right of the chart: each layer's share of the session's tokens and its cost, then the total,
  and the call and message counts on the baseline row.
- **The x-axis** under the chart: the running total of tokens used in the session, each label under a notch that
  marks the message it belongs to.

## Concepts

| Term | Meaning | Where it comes from |
|---|---|---|
| **Call** | One request to the model. A message with no tool use is 1 call. Each round of tool use ends one call and starts another, so a message that reads a file, edits it and replies is about 3 calls. | One assistant API response |
| **Re-read** | Tokens the call read from the prompt cache. Every call re-sends the whole conversation (the "document"), so this is roughly the document size. | `usage.cache_read_input_tokens` |
| **New input** | Tokens the call read for the first time (uncached, plus tokens written to the cache). | `usage.input_tokens + usage.cache_creation_input_tokens` |
| **Output** | Tokens the model wrote, thinking included. | `usage.output_tokens` |
| **Cost** | What the call would cost at API list prices for its model (see [Pricing](#pricing)). Not what a subscription plan counts against its limits: that formula is not published. | `message.model` and the usage fields above |

Each call re-reads the whole document, so **total re-read ≈ calls × average document size**. In a
long session, re-reads are most of the tokens. The number of calls is the multiplier.

## Inputs

1. **Status line JSON on stdin.** Only `.transcript_path` is used: the path to the session
   transcript (JSONL). Plan usage (`rate_limits`) is deliberately not shown.
2. **`COLUMNS` environment variable.** Claude Code sets it to the terminal width. `/dev/tty` is
   **not** available to the status line command, so `stty size` fails.

## Reading the transcript

The transcript is JSONL, one entry per line.

1. **Calls are `type == "assistant"` entries with `message.usage`.** `message.model` gives the
   prices. `usage.cache_creation.ephemeral_5m_input_tokens` and `ephemeral_1h_input_tokens` split
   cache writes by lifetime; when `cache_creation` is missing, all of `cache_creation_input_tokens`
   is priced as a 5-minute write.
2. **Deduplicate by `message.id`.** One API response is written as several lines, one per content
   block (thinking, text, tool_use), and each line repeats the same `usage`.
3. **Skip `isSidechain == true`.** Those are subagent entries. Subagent usage is not counted (a
   known limitation).
4. **A user message**, the thing that starts a new bar, is an entry with `type == "user"`,
   `isMeta != true`, `isSidechain != true` and `isCompactSummary != true`, whose `message.content`
   is a string or an array containing a `text` block.
   - Entries whose content is only `tool_result` blocks are tool results, not user messages.
   - `isMeta` entries are injected context, such as skill text.
   - "[Request interrupted by user …]" entries count as messages. They get no calls, so they draw
     no bar.
5. **`isCompactSummary == true` starts a new document.** After compaction the call list is cleared
   so the chart starts over. `/clear` starts a new transcript file, so it resets the chart
   naturally.

## The chart

### Data per bar

Calls are grouped by user message. For each message: calls = count, and f, n, o = the average cost
per call of re-read, new input and output, in dollars. Nothing is scaled: a layer is as tall as
what it cost.

### Pricing

Per million tokens, `[input, output, cache read]`, matched on the model id:

| Model | Input | Output | Cache read |
|---|---|---|---|
| Fable 5.2, Mythos 5.2 | $8 | $40 | $0.20 |
| Fable 5.1, Mythos 5.1 | $10 | $50 | $0.25 |
| Fable 5, Mythos 5 | $10 | $50 | $1.00 |
| Opus 5.5 | $4 | $20 | $0.20 |
| Opus 5, Opus 4.5 to 4.8 | $5 | $25 | $0.50 |
| Sonnet 5.5 | $2 | $10 | $0.10 |
| Sonnet 5 | $2 | $10 | $0.20 |
| Sonnet 4.x | $3 | $15 | $0.30 |
| Haiku 5.5 | $0.10 | $0.50 | $0.01 |
| Haiku 4.5 | $1 | $5 | $0.10 |
| anything else | priced as Opus 5.5 | | |

- Cache writes cost 1.25× input for the 5-minute cache and 2× for the 1-hour cache. Claude Code
  uses the 1-hour cache, so new input is usually priced at 2×.
- Prices are from the Claude API reference dated 2026-11-03. Update the `price` table in
  `skyline.sh` when they change.
- Not modeled: Haiku 5.5's higher rate for prompts over 100k tokens, fast mode, and calls that are
  not in the transcript (such as the session title), so the total runs a little under Claude
  Code's own `cost.total_cost_usd`.

### Width and growth

- **One column per call, never squeezed.**
- **The chart grows to the right** up to `W = STATUSLINE_CHART_WIDTH`, default `COLUMNS − 80`,
  minimum 20.
- **When the calls no longer fit in W, the oldest whole messages scroll off the left.** A message
  is never cut in half. The count label then says `last 49 of 59 messages · 154 calls`.

### Height and scale

- **Rows:** `STATUSLINE_CHART_ROWS`, default 6.
- **Top of chart (M):** the first of 1¢, 2¢, 5¢, 10¢, 20¢, 50¢, $1, $2, … that is **at least as
  tall as the tallest bar** in view. The tallest bar nearly fills the chart, which leaves the small
  layers enough cells to show. A pricier message bumps the scale up a step.
- **Y-axis labels:** M on the top row and M/2 on row `ROWS/2 − 1` (0 = bottom), right-aligned in 5
  characters, formatted as `5¢`, `2.5¢`, `50¢`, `$1`. Costs are handled in tenths of a cent so the
  scale steps stay whole numbers.

### Drawing each cell

- **Every cell is one solid color, filled or empty.** No partial-height blocks, no backgrounds.
- Layer tops per column, rounded to the nearest row: `c1 = round(f/M × ROWS)`,
  `c2 = round((f+n)/M × ROWS)`, `c3 = round((f+n+o)/M × ROWS)`. `c3 ≥ 1` if the column has any
  cost, and `c1 ≤ c2 ≤ c3`.
- Row r is re-read if `r < c1`, new input if `r < c2`, output if `r < c3`, otherwise empty.
- **Glyph:** `█`, except the first column of each message uses `▐`, which leaves a thin gap so
  adjacent messages read as separate bars. A column taller than the chart gets `▲` in its top cell.
- **Colors** (256-color foreground): re-read `38;5;73` teal, new input `38;5;179` amber, output
  `38;5;167` red.

### Labels

Labels follow the bars directly, so they move right as the chart grows. From the top:

| Row | Label |
|---|---|
| `ROWS − 1` | `■ output`, its share of all session tokens (`%6.1f%%`) and its cost |
| `ROWS − 2` | `■ new input`, the same |
| `ROWS − 3` | `■ re-read`, the same |
| `ROWS − 4` | `total`, all tokens and cost, bold on a light grey band (colour 250) that starts under the `■` column (only when `ROWS ≥ 5`) |
| `0` | dimmed `re-read now 3.4¢ per call`: what the last call's re-read cost, so what re-reading the current context costs once (only when `ROWS ≥ 5`) |
| baseline | the message count in bold violet (`38;5;141`, a color no bar layer uses), then the call count |

Token counts are right-aligned in 7 characters so the `·` and costs line up. Session totals cover
all calls in the transcript, including those that scrolled off or came before a compaction.
A dimmed `─` baseline as long as the bars sits under the chart.

### X-axis

Under the baseline, labels show how many tokens the session had used before a message (re-read, new input and
output together): all calls, including
those that scrolled off or came before a compaction. Each label starts under the first column of
its message, and a `┬` in the baseline above it marks that column. Labels go left to right. One is
skipped unless it starts at least `GAP` (4) columns after the previous label ends, or if it would
run past the bars. Format: `0`, `842.0k`, `12.3M`. The `┬` is centered in its column while each bar
starts with a half-width gap, so the notch sits slightly left of where the bar's color begins.

## Pitfalls

Each of these broke the display at least once.

1. **Claude Code trims leading whitespace from every status line row**, which shifts rows left and
   jumbles the chart. Empty cells, axis padding and the gap before the labels use the Braille
   blank `⠀` (U+2800), which looks empty and is not trimmed.
2. **Background colors are not drawn.** One color per cell.
3. **Partial blocks** (`▁▃▅`) show up as floating slivers, and only the top of a bar could use
   them: a partial block between two layers needs a background color. Tried again for exact bar
   heights, and it looked off. Whole cells only.
4. **Thin dark lines between rows** come from the terminal's line spacing. Set line height to 1.0.
5. **No `/dev/tty`.** Use `COLUMNS` for width.
6. **Box-drawing characters can't line up with half-cell gaps.** A notch on every message looked
   cluttered, so only the labeled messages get a `┬`.
7. **The awk program sits inside single quotes in bash.** An apostrophe in an awk comment ends the
   program and blanks the chart.
8. **`tail -r` exists only on macOS.** Lines are reversed with awk instead.
9. **`LC_NUMERIC=C`** keeps `printf '%.0f'` working in locales with a comma decimal separator.
10. **BSD awk pads `printf` widths by bytes.** The cent sign is two bytes, so the y-axis labels
    are padded by hand.
11. **Awk names are global.** A scalar with the same name as an array (`cf`) stops the whole
    program.
12. **Performance:** the transcript is read once with `jq -n 'reduce inputs …'`, which streams
    instead of slurping. About 0.3 s on a 0.5 MB transcript and 0.9 s on a 12 MB one.

## Acceptance checks

Run `echo '{"transcript_path":"<path>"}' | COLUMNS=200 ./skyline.sh`
and check:

- [ ] A message with 1 call is 1 column wide, and a message with 11 calls is 11 columns.
- [ ] Every column stacks bottom-up as re-read, new input, output.
- [ ] With leading whitespace stripped (`sed 's/^ *//'`), the rows still line up.
- [ ] Every label row starts in the same column.
- [ ] Duplicate transcript lines with the same `message.id` are counted once.
- [ ] A fresh session (1–2 messages) draws a short chart with a small top, such as 5¢ or 10¢.
- [ ] A session with Opus and Sonnet calls prices each call at its own model.
- [ ] More calls than `W` scrolls whole messages off and shows `last N of M messages`.
- [ ] Right after the user sends a message (0 calls yet), nothing errors.
- [ ] A transcript whose last entry is a compaction summary draws no chart until the next call.
- [ ] The legend's layer costs add up to the total.
- [ ] The x-axis labels increase left to right, each sits under a `┬`, none run past the bars, and
      at least 4 columns separate them.

---
name: fruxon-agent-mode
displayName: Read fruxon's output and recover from errors
description: >
  The fruxon CLI's machine contract: what its exit codes (2, 10-18)
  mean, the {"error":{...}} envelope on stderr, commands that refuse
  without --yes (exit 16), and the JSON / NDJSON shapes that `agents
  draft run`, `agents sandbox stream`, `agents sandbox test`, and
  `agents tests watch` emit. Load when a fruxon command fails or
  refuses, when you need to parse one of those streams, or when
  scripting the CLI from CI.
---

This is the contract the `fruxon` CLI keeps with a program driving it:
how to read what a command returns, and how to recover when it fails.
Every behavior here is tested and stable; prefer it over inferring from
`--help` text. For *what to do* — build an agent, debug a run, wire an
integration — load the task guides listed at the end.

## Agent mode — what it is, how it's detected

The CLI auto-detects "agent mode" from any of these environment
signals (true if any is set):

- `FRUXON_AGENT_MODE=1` — explicit opt-in
- `CLAUDECODE=1` — set by Claude Code in spawned shells
- `CODEX_THREAD_ID` (any value) or `CODEX_CI=1` — set by Codex in
  spawned shells
- `CI=true` / `CI=1` — universal automation marker

In agent mode the CLI:

- Defaults every `--output` to `json` (humans get `text`)
- Keeps stdout to the JSON document alone; warnings, notes and hints go to
  stderr. Parse stdout on its own: `2>&1` mixes those lines in front of
  the JSON and the parse fails (`Expecting value: line 1 column 6`). A
  command's warnings are also inside its JSON where it has a `warnings` field

Commands share one shape by verb (the CLI command standard): every `create`
and `update` takes its body as `--file` (`-` for stdin) and prints that body's
JSON Schema with `--schema`. An `update` changes only what you send — fields
left out keep their values — and its flags are shortcuts that win over the
file. The exceptions say so in their `--help` ("replaces the whole …"): start
those from the resource's own `get -o json`.
- Drops banners, spinners, and chrome from stderr
- Switches `fruxon agents draft run` and `fruxon agents tests watch` to
  newline-delimited JSON on stdout
- Refuses any path that would block on stdin (`--edit`, missing `--yes`)
  with a typed exit code instead of hanging
- Turns `fruxon login` into a relay: the approval link comes out as JSON
  for you to hand to the human (see "Signing in" below)

## Signing in from an agent

If `FRUXON_TOKEN` is set, every command already uses it — skip login.
Otherwise `fruxon login` runs the device flow and needs the human only for
one click. Run it **in the background** (it waits up to the grant's expiry,
~10 minutes, far past a foreground tool timeout) and read its stdout:

```
{"event":"device_authorization","verification_uri_complete":"https://app.fruxon.com/device-auth?user_code=WDJBMJHT","verification_uri":"https://app.fruxon.com/device-auth","user_code":"WDJB-MJHT","preset":"developer","expires_in_seconds":600,"action":"Relay …"}
```

Relay `verification_uri_complete` and `user_code` to the human and ask them
to approve it in their browser. The command polls on its own and, once
approved, prints `{"event":"signed_in","workspace":…,"key":"fx_pat_…(redacted)"}`
and exits 0; an expired grant exits `12`. The key goes straight to the
keychain — never ask for one, and never put a key on a command line.
`--preset maintainer` requests deploy rights.

## Exit codes — typed, stable, sufficient for retry logic

Every failure classifies into one of these:

| Code | Slug | Meaning |
|---:|---|---|
| 0 | — | Success |
| 1 | `generic` | Unclassified failure (legacy paths, user-cancel). |
| 2 | `usage` | Parse error — unknown flag, missing argument, unknown command, a group invoked with no subcommand. At every depth, including a bad flag on `fruxon` itself. Never a crash report. |
| 10 | `auth_required` | 401/403, no credentials, missing scope |
| 11 | `not_found` | 404 — the agent / integration / tool / key doesn't exist |
| 12 | `validation` | 400/422, bad flag value, malformed body, pre-flight failed |
| 13 | `conflict` | 409 — draft moved, version mismatch |
| 14 | `server_error` | 5xx, mid-stream server failure |
| 15 | `network_error` | Couldn't reach the API |
| 16 | `interactive_required` | A blocking prompt was hit in agent mode |
| 17 | `run_failed` | The request went through, but what it started FAILED: the agent run, partway (`agents draft run`), or the message carrying a new form link (`triggers ledger resend-form-link`, outcome `FAILED`). The envelope's `message` names the failing step and its error, or what the channel said; don't retry blindly — fix what it says. |
| 18 | `retry_later` | Refused for now, and the server said when to try again: `triggers ledger resend-form-link` within 5 minutes of the question changing (`TOO_SOON`). The `message` names the time and `-o json` carries it as `retryAfter`; wait until then, then retry. |
| 141 | — | stdout's reader left early (`fruxon describe \| head`): 128 + SIGPIPE, like any Unix tool. No envelope, no crash report — nothing went wrong. |

A driver branching retry/abort decisions should match on these
numbers, not on prose. The codes are picked outside Python's (0/1/2)
and shell's (126+) common range so they don't collide.

## Error envelope — every failure speaks JSON

In agent mode, every error path emits a single JSON line on **stderr**
(your stdout stays reserved for the command's primary output):

```json
{"error":{"code":"auth_required","message":"No workspace found.","exit_code":10,"hint":"Run fruxon login --workspace <id>..."}}
```

Fields are stable across releases. `code` is the slug from the exit-
code table above. `message` is plain text — Rich markup is stripped.
`hint` may be absent when there's no actionable next step. To recover,
read stderr's last JSON line on non-zero exit.

`request_id` is present when the failure came from an API request: the
`X-Correlation-ID` the CLI sent, which the server writes on every log
line for that request. If you tell the human the platform failed (exit
14 or 15), give them this id to quote to support. The last failure is
also kept in `<config dir>/last-failure.json` (no arguments or option
values in it).

`server_code` is present when the server refused with a machine-readable
reason of its own, passed through unchanged: `record_key_taken`,
`record_precondition_failed`, `not_linkable`. `code` says which *kind* of
failure it was (`conflict`); `server_code` says which one, so branch on it
when a command documents its codes. `field` is present when the refusal is
about one request field: for a refused record value, the record field's key
(or `parentId`). Fix that value and retry; the message is for people.

`feedback` is present on a server error (exit 14): the command that
reports it, `fruxon feedback "<what you were doing>"`. A crash
(`internal_error`) puts the same command, with its `--crash-log`, in
`report`. See "Reporting a problem" below for when to offer it — it sends data to
Fruxon, so it runs only once the human agrees.

## Interactive guards — what to do when you hit one

These paths block on a human under normal use; in agent mode they
fail fast with exit `16` (`interactive_required`) instead of hanging.
There are two kinds, and they are handled differently.

**Missing input.** The command wanted something typed into a prompt or
an editor. Supply it on the command line and run it again:

| Path | What to pass |
|---|---|
| `fruxon agents draft run --edit` | The value via `-p key=value` or `--params file.json` |
| `fruxon feedback` with no message (it would open an editor) | The message as the argument — and only once the human has agreed to send it (see "Reporting a problem"). If it still exits 16, telemetry is off on this machine and agent reports are off with it: tell the human instead. |
| `agents draft run --file <other>` replacing an existing server draft (a file other than the pulled one, or `-`) | `--restore` runs it as a one-off and puts the current draft back afterwards (what you want for a control/A-B variant). Keeping it in the draft instead needs `--yes`, which is a confirmation: ask first, since the server draft is what `revisions create` publishes. |

**A confirmation.** The command deletes something, spends money, sends
a message, or changes what a live agent does, and `--yes` is the
human's "yes, do it". **Never add `--yes` on your own.** Stop, tell the
human what the command will do (the table says what to mention; the
refusal often names counts or credits), and ask. Add `--yes` only after
they say yes to that action in this conversation. A general "go ahead"
earlier, or a request to build or test something, is not a yes to
deleting, spending, or messaging anyone. If they say no, leave it.

| Command | What to tell the human before they confirm |
|---|---|
| `keys delete` | The key stops working for whatever uses it. Cannot be undone. |
| `agents tests delete` | The saved test chat is deleted. |
| `agents budget delete` / `triggers budget delete` | The spending limit is removed. |
| `conversation-imports confirm` / `agents reply-style import` | It stores customers' chats and deletes the uploaded files. Who is who is checked first; a refusal (exit 12) says which participants need a role. |
| `agents reply-style confirm-build` | The build reads the rest of the conversations and spends model credits; the estimate shown is the one they confirm. |
| `agents reply-style activate` / `off` / `delete` | It changes how the agent writes to customers from their next turn. |
| `conversation-imports delete`, `agents reply-style detach` / `discard` / `cancel-build` | What is removed or stopped. |
| `agents improvements approve` | It deploys a new revision to all traffic. Pass `--expected-base` and `--version` as you showed them the card (`improvements get -o json`: `baseRevision` is not the live one — read `agents get` for `currentRevision`); if either value moved, nothing is sent (exit 13). |
| `agents improvements settings --on` / `--run-on` / `review` | Reviewing spends every day, in credits on Fruxon's reviewer model or from the review budget on a model of their own, and `--run-on` changes which; `review` spends it on one conversation now (the refusal names the credits). |
| `agents improvements compare` / `recheck` | Every replayed conversation runs the agent twice and a judge once, at a cost. `--wait` blocks until the runs end; `results` reads them later. |
| `agents improvements revise` | The reviewer's model reads every confirmed-worse case, charged to the review budget or in credits on Fruxon's model. |
| `agents evaluations cancel` | The running evaluation stops. |
| `agents improvements dismiss` | The reviewer reads the reason in every later review, and `WRONG` is never raised again — use the reason the human gave. |
| `agents draft evaluate` | It costs real money; the refusal quotes the sample count. |
| `agents approvals respond` / `cancel` | This answers a *human-in-the-loop* gate, and a response can run the gated tool. Only the human decides approve or reject; never pick one for them. |
| `agents memory forget-subject` | It irreversibly deletes a subject's memories (GDPR forget). |
| `agents memory reset-sandbox` | It deletes the agent's sandbox-realm memories (live ones are kept). |
| `triggers fire` | It runs the bound agent(s) now, with their cost and side effects. |
| `triggers ledger resend-form-link` | It messages the person the question again with a new link, and the link they have stops working. Each outcome but `SENT` has its own exit: `NOT_OPEN` 13, `FAILED` 17, `TOO_SOON` 18 (wait until `retryAfter`). |
| `triggers ledger walk` | Every step is a paid model run on the agent's test budget (up to `--max-steps`, default 10). It writes nothing; read `stopped.code` in the JSON, since it exits 0 whenever it ran. |
| `triggers delete` / `unbind` | It removes the trigger / its agent wiring. |
| `integrations configs publish` | Every tool call that resolves the config switches to the new revision immediately. |
| `participants delete` | It removes the participant from the network. |
| `capabilities delete` | It removes the capability from the routing vocabulary. |
| `participants unbind` | It removes the participant from the agent's consult roster. |
| `consult-pins delete` | It removes the deterministic routing override. |
| `knowledge-bases withdraw-notice` | Agents stop being given the notice on their next turn, and each conversation that was given it is told there that it ended. A notice that already ended is reported and nothing is sent. |
| `knowledge-bases review-approve` / `review-reject` | With auto-publish on, an approval reaches agents within minutes. |
| `knowledge-bases archive` / `delete` / `apply` / `delete-document` / `correct`, `knowledge-bases source sync` / `resume` / `fork` / `delete` | What changes. `delete` and `delete-document` cannot be undone; `archive` is the reversible path for a base. |
| `records erase-owner` | It erases every record the contact owns of every `PERSON` type in the Application, deleted ones and their history included, for good. Count first: `records count <type> --owner <id>` per `PERSON` type. |
| `records enrichment start` / `reenrich` / `retry-failed`, `records enrichment set` changing `--read` while it runs | Each runs the agent once per record (the count is the confirm the backend checks). Show the cost of one first: `records enrichment dry-run <type>`. `pause` needs no `--yes`. |
| `records enrichment off` | Its automation and work history are deleted; enriched values stay. |
| `records sync confirm-deletes` | It deletes the rows a sync's delete guard held back; the refusal names how many (`heldDeletableNow`). Show them first (`records sync status <type> -o json`, `records list <type> --held`); `records sync dismiss-deletes` keeps them and needs no `--yes`. |

## Workspaces — one key each, named per command

A Fruxon key is a **(user x workspace)** credential. It is stored in one
workspace's residency cell and authenticates only at that cell's host, so
there is no install-wide key: signing in happens once per workspace and
each keeps its own.

Every command takes `--workspace <id>`, and so does the root, ahead of the
command: `fruxon --workspace <id> <command> …` (short: `-w`). Without either,
`$FRUXON_WORKSPACE` and then the stored default are used. A command's own
flag beats the root one, which beats the env var. The CLI resolves the
workspace first, then that workspace's key *and* host together — they cannot
be mixed, so a workspace in another cell is reached at that cell's host
either way.

Prefer the root form when building calls: one place for the workspace, the
same on every command, and it survives being prepended to a command an
earlier step produced. Pass it as two separate arguments — a single string
`"--workspace acme-corp"` is one argument and fails with exit `2`.

```bash
fruxon workspaces list                         # what this machine holds, offline, no auth
fruxon --workspace acme-corp agents list       # run against one, whatever the default is
fruxon agents list --workspace acme-corp       # same, flag on the command
fruxon --workspace acme-corp whoami            # which key + host that resolves to, and why
fruxon workspaces use acme-corp                # change the default
fruxon login --workspace acme-corp             # add one (does NOT evict the others or move the default)
fruxon logout --workspace acme-corp            # drop one; --all drops every one
```

`--base-url` works the same way at the root (`fruxon --base-url <host> …`),
for a backend the stored records don't know about — staging, local.

Naming a workspace this machine holds no key for fails **locally**, before
any request, with exit `10` (`auth_required`) and a hint naming the login
to run — the `hint` lists the workspaces that *are* signed in, so recover
by picking one of those or running the login it names. Do not read that as
a permissions problem; nothing was sent.

`FRUXON_TOKEN` is the exception and stays unkeyed: when set it is used
verbatim with whatever workspace was resolved. That is the CI path, and
the caller exporting it is the one asserting the two match.

`fruxon login` is additive and never prompts to replace a stored key, so
it has no interactive guard beyond needing a browser (see Interactive
guards above). It also leaves the default where it was — other sessions on
the machine share it — unless you pass `--set-default`. Prefer
`--workspace` per command over moving the default.

## Discovery — one call to learn the whole CLI

Two commands, both offline, no auth required, both JSON in agent mode:

```
fruxon describe                # the whole command tree, schema_version'd
fruxon examples [topic]        # curated pasteable invocations
```

`describe` is the single most useful call: it returns every command
path, its arguments, options (long + short), types, defaults, choices,
repeatable flags, hidden flag, and curated examples per top-level
group. Read it once and you're fluent. The document is versioned via
`schema_version` at the top — if you parse it, pin to the major you
saw. After an exit `2` (usage error), re-read the command's entry in
`describe` rather than guessing another flag.

### Leaving the repo knowing Fruxon — `fruxon init`

When you work in a git repository whose agents run on Fruxon, the bare
`fruxon` manifest lists `"init": "fruxon init"` under `next` if the repo's
`AGENTS.md` has no current Fruxon block. Offer it to the human: it writes a
short block (workspace, the repo's agents, where to start) into `AGENTS.md`
and an `@AGENTS.md` line into `CLAUDE.md`, so the next agent that opens the
repo starts out knowing to use this CLI. It edits files in their repo, so
ask first; `fruxon init --dry-run` shows the diff. Name the agents with
`--agent <id>` (repeatable). Text outside the block's markers is never
touched. Leave committing to the human.

## Output shapes

### `agents validate` and `agents draft validate`

`fruxon agents validate <agent> -p k=v` pre-flights run parameters. Returns:

```json
{
  "valid": true,
  "errors": []
}
```

…or, with findings:

```json
{
  "valid": false,
  "errors": [
    {"parameter": "user_qury", "code": "unknown_parameter", "expected": ["user_query"]},
    {"parameter": "user_query", "code": "missing_required", "expected": "string"}
  ]
}
```

Crucially, every finding is surfaced in **one pass** — don't iterate
one-error-at-a-time. The `code` slugs are stable: `missing_required`,
`unknown_parameter`, `wrong_type`, `invalid_option`. Validation fails
with exit 12; valid payloads exit 0. `fruxon agents draft validate`
lints a draft *body* with the same `{valid, errors}` envelope and exit
code, plus an advisory `warnings[]` that never flips `valid`.

### `agents draft run` — NDJSON event stream in agent mode

```
fruxon agents draft run my-agent -p user_query="hello"
```

Emits one JSON record per line on stdout. Frame:

```json
{"type":"start","schema_version":2,"agent":"my-agent"}
{"type":"text","delta":"Hel"}
{"type":"text","delta":"lo."}
{"type":"tool_call","id":"tc-1","name":"search","display_name":"GitHub search",
  "integration_id":"github","tool_type":"Api","arguments":{"q":"x"},
  "start_time_ms":1700000000000}
{"type":"tool_result","id":"tc-1","status":"succeeded","result":{"hits":3},
  "end_time_ms":1700000000042}
{"type":"usage","input_tokens":100,"output_tokens":250,
  "cached_tokens":30,"cache_write_tokens":12,"thinking_tokens":5,
  "web_search_calls":2}
{"type":"done","agent":"my-agent","record_id":"rec-99","session_id":"sess-1",
  "duration_ms":1234,"total_cost":0.0012,"input_cost":0.0008,
  "output_cost":0.0004,"cache_write_tokens":12,"cache_write_cost":0.0001,
  "web_search_calls":2,"web_search_cost":0.0002,
  "provider_reported_cost":0.0011,"agent_revision":7}
```

Stream `text.delta` strings in arrival order to reconstruct the
response body. Match `tool_result.id` to the corresponding
`tool_call.id`. Branch on `tool_result.status` (`succeeded` /
`failed` / `cancelled`) for the authoritative pass/fail signal —
don't infer from `result` shape. The `done` record carries the
`record_id` you'll pass to `fruxon agents executions trace` for post-mortem inspection.

**Event types you'll see** (all on a single ``run`` may overlap):

| `type` | When | Key fields |
|---|---|---|
| `start` | First | `schema_version`, `agent` |
| `draft` | `--file` runs only, right after `start` | `action` (`replaced` / `created` / `unchanged`), `file`, `tracked`, `from_version`, `to_version`, `restore`, `sidecar` (`updated` / `created` / `untouched`) |
| `text` | LLM streamed text | `delta` |
| `tool_call` | Agent dispatched a tool | `id`, `name`, `arguments`, `integration_id`, `tool_type` |
| `tool_result` | Tool finished | `id`, `status`, `result`, `end_time_ms` |
| `status` | Backend state change | `status` |
| `usage` | Near end of stream | `input_tokens`, `output_tokens`, `cached_tokens`, `cache_write_tokens`, `thinking_tokens`, `web_search_calls` |
| `done` | Terminal | `record_id`, `session_id`, `duration_ms`, costs (incl. `cache_write_cost`, `web_search_cost`), `provider_reported_cost`?, `agent_revision` |
| `error` | Terminal on failure | `message`, `code`? |

**A run that FAILED partway** still ends with `done`. The CLI reads the
run's status from its execution record and, when it is FAILED, adds
`status: "failed"`, `error` and `failed_step` (`name`, `type`, from the
trace) to `done`, prints the `run_failed` envelope on stderr and exits
`17`:

```json
{"type":"done","agent":"my-agent","record_id":"rec-99","session_id":"sess-1",
  "status":"failed","error":"OAuth credentials are not configured for this integration.",
  "failed_step":{"name":"Send email","type":"TOOL"}}
```

`--output json` (non-streamed) carries `status` (`COMPLETED`,
`WAITING_FOR_ASYNC`, `FAILED`, …) and `error` on every run, plus
`failedStep` on a failed one, and exits `17` the same way.

Cost-breakdown fields on `usage`/`done` are additive: backends that
don't track a bucket omit the key, so treat a missing field as 0.
`provider_reported_cost` is the exception — it's omitted when the
LLM provider reported no cost at all, which is not the same as $0.

**HITL pause.** If the run paused for human approval, `done` carries
`status: "waiting_for_human"` and `human_approval_request_id` instead
of the trace fields — same `type: "done"`, distinguished by the
`status` field:

```json
{"type":"done","agent":"my-agent","record_id":"rec-99","session_id":"sess-1",
  "status":"waiting_for_human","human_approval_request_id":"har-7"}
```

**The `draft` record.** The server only runs its stored draft, so
`draft run --file` pushes the body into the server draft first. The
`draft` record says what that did: `replaced` with `restore: false`
means the draft `revisions create` publishes from now holds `file`
(`from_version` → `to_version`). With `--restore` the previous head is
pushed back when the run ends (success or failure); a restore that
loses a race exits `13` and saves the previous head under
`.fruxon/agents/restore/`. `--output json` (non-streamed) carries the
same object as a top-level `draft` key, plus `restored_version`.

**Step traces.** `fruxon agents draft run` additionally emits
`{"type":"step_trace","id":"…","name":"…","step_type":"LLM_STEP",
"status":"succeeded","duration_ms":1234}` as each step of the run (an
LLM call, an approval wait) starts and finishes — useful for CI gates
that need per-step cost attribution. Tool calls come as `tool_call` /
`tool_result` instead.

On failure, a single `{"type":"error","message":"…","code":"…"?}`
record is emitted before exit. The schema_version field on `start`
is the parser-pinning point: bump = breaking shape change.

### `agents sandbox stream` — a second NDJSON stream (network testing)

`fruxon agents sandbox stream <session>` follows a *sandbox* run (one
opened with `agents sandbox open`, driven by `turn` / `fire`). It's a
different event taxonomy from `draft run` — it reports the agent's
network behavior, not token-by-token text:

```json
{"type":"start","schema_version":1,"stream":"sandbox","session":"s_abc"}
{"type":"tool_call","toolName":"search","toolCallId":"tc-1","argsSummary":"…","executionRecordId":"8c0e…","rootExecutionRecordId":"8c0e…","agentId":"support"}
{"type":"tool_result","outcome":"completed","resultSummary":"…","executionRecordId":"8c0e…","rootExecutionRecordId":"8c0e…","agentId":"support"}
{"type":"pending_consult","advisor":"finance","question":"…","operationId":"op_1","advisorIsAgent":true}
{"type":"reply","text":"Your refund is processed.","at":1719158400000}
{"type":"turn_complete","outcome":"replied","executionRecordId":"8c0e…","rootExecutionRecordId":"8c0e…","agentId":"support"}
{"type":"stopped"}
```

`turn_complete` names the turn's run: open its trace with
`fruxon agents executions tree <agentId> <rootExecutionRecordId>` (or
`executions trace <agentId> <executionRecordId>`). An `operationId` names a
paused operation, not a run, and 404s there. A run that failed before
returning has no `executionRecordId` on `turn_complete`; the CLI fills it
in from the turn's tool frames when they named one.

It runs until `turn_complete` (outcome `replied` / `silent` /
`suspended` / `failed`), then exits 0 — a parked run emits
`turn_complete` with outcome `suspended`. `blocked` frames report real
sends the sandbox prevented — assert on them for "no-leak" tests.
`typing` / `status` / `heartbeat` liveness frames are dropped in agent mode.
A `tool_call` / `tool_result` for `escalate_to_human` carries
`"rehearsal": true`: in the sandbox nobody is paged and no row reaches
`fruxon escalations list`, so do not wait for one there.

**The stream shows only what happens after it connects.** Nothing is
replayed and `turn_complete` is never stored, so a turn that ended before
`stream` attached never shows, and `stream` waits forever. A silent turn
records no transcript row either, so `--poll` can't show it. Send with
`--wait` instead — `agents sandbox turn`, `fork --send`, `fire` and
`agents improvements test --send` all take it. It opens the stream before
the turn goes out and follows it to `turn_complete`, printing a `sent`
record (what the command prints with `-o json`) after `start`:

```json
{"type":"start","schema_version":1,"stream":"sandbox","session":"s_abc"}
{"type":"sent","status":"accepted","session":"s_abc","revisionPolicy":"DRAFT","confirmWrites":true}
{"type":"tool_call","toolName":"stay_silent","toolCallId":"tc-1","argsSummary":"…"}
{"type":"turn_complete","outcome":"silent"}
{"type":"stopped"}
```

A turn or fire sent with `--route` adds `"sandboxRouting": {"<connectionId>": "READ_THROUGH"}`
to `sent` (`LIVE` shows as `NONE`, its wire name).

`agents draft run --queued --wait` prints this stream too, not the
`draft run` one above: the run is queued on a sandbox session (one is opened
unless `--session` names yours), so it can park on `spawn_subtasks`, `ask`
or an approval, and is not cut off at the server's request timeout. Its
`sent` record is `{"status":"accepted","session":…,"agent":…,"baseRevision":…}`,
plus `draft` for a `--file` run. Without `--wait` the command prints that
record and returns.

For `fork --send --wait` the `sent` record is the fork (`sessionId`,
`participantId`, `targetSessionId`, `resendText`, …). `--wait` exits 0 only
after `turn_complete`. If the stream closes first, or `--timeout` seconds pass
(default 300 — a turn the server accepts without starting a run never sends
`turn_complete`), `stopped` follows the last frame and the command exits 1
with an error envelope. Whatever you missed, the run itself is in
`agents executions list <agent> --origin TEST --session <ts_…>`.

Resolve a gate **out-of-band**: `agents sandbox answer <session>
<operationId>` for a `pending_consult`, `agents approvals respond` for a
`pending_approval` (it carries `requestId`). To see the resumed reply,
start `stream` (in the background) *before* you resolve the gate.

`agents sandbox fork` returns both `resendText` and `prefillText`. If you
send the customer's message yourself, send `resendText`: the platform
frames every inbound turn, so `prefillText` would reach the agent framed
twice. (`fork --send` does this for you.)

### `agents sandbox test` — one verdict, not a stream

To *assert* network behavior rather than watch it, write a scenario file and
run `fruxon agents sandbox test <file-or-dir>`. It drives the sandbox for you
(steps + scripted `responders` for the gates) and returns a single JSON
verdict — no stream to parse:

```json
{"passed": false, "total": 1, "passed_count": 0,
 "results": [{"name": "refund-flow", "agent": "support-bot", "passed": false,
   "revisionPolicy": "PUBLISHED",
   "turns": [{"step": 1, "kind": "turn", "revisionPolicy": "PUBLISHED", "outcome": "replied",
              "executionRecordId": "8d1f…", "agentRevision": 3}],
   "assertions": [{"kind": "reply_contains", "passed": true, "detail": ""},
                  {"kind": "no_blocked", "passed": false, "detail": "expected no blocked sends, got ['telegram:123']"}],
   "failures": ["expected no blocked sends, got ['telegram:123']"], "transcript": [/* frames */]}]}
```

Exit **0** = all scenarios passed, **1** = an assertion failed (fix the
agent), **12** = a malformed scenario file, **10–15** = couldn't run
(auth/network — fix the setup). `--junit <file>` writes a JUnit report for CI.
This is the agent-authored e2e gate: write the file, run one command, branch on
`passed`.

Steps run the **deployed** revision unless the scenario says `revision: draft`
(your draft) or `proposal: <card>` (an improvement card's change) — at the top
level or on one `turn` / `fire` step. Each result's `turns` say which
`revisionPolicy` every step ran and the `agentRevision` its run executed;
check them before trusting a pass. Scenario files are strict: an unknown key
anywhere (a `draft: true`, say) is exit 12 naming the key's path and the
allowed keys, never silently ignored. The full format — setup blocks,
responders, every assertion, and the recipe for a throwaway tester the agent
answers — is `fruxon guides show sandbox-scenarios`.

### Draft state and `tests watch`

Every read command emits a parseable shape; every write command echoes
the server's response so you don't need a follow-up GET. Highlights:

- `fruxon agents draft status` — booleans `local_edits` and
  `needs_reconcile` for direct branching ("if local_edits: push", "if
  needs_reconcile: pull").
- `fruxon agents draft pull` — `source` enum tells you whether you
  picked up in-progress edits (`existing_draft`) or seeded from a
  deployed body (`revision`). Seeding can fail with **12** on a legacy
  multi-step revision that has no single definition to fork; nothing is
  written in that case, so there is no half-file to clean up.
- `fruxon agents draft push` — echoes the post-write `version`, usable
  as the next `If-Match` without re-fetching.
- `fruxon agents tests watch` — long-lived NDJSON stream:
  `{"type":"start"}` → `{"type":"stream_live"}` → `{"type":"event",...}*`
  → `{"type":"stopped"}` on Ctrl-C. An event that moved a chat's latest
  turn also carries `state` (`RUNNING` when a turn starts; `IDLE` with a
  reply, `FAILED` or `WAITING` without one) and `turn`
  (`started_at`, `ended_at`, `execution_record_id` — each only when
  known). Wait for a test started elsewhere by watching its chat until the
  state leaves `RUNNING`; on `FAILED`, `fruxon agents tests show <agent>
  <chat>` names the failing step and its error on stderr.
- `fruxon agents tests list -o json` — each chat carries the same `state`
  (always) and `turn` (unless `IDLE`), in the server's camelCase.

## Reporting a problem

`fruxon feedback "<message>"` files a report with Fruxon support. It
sends what you write, plus the last failed command (its name, error and
request id), to Fruxon, so **ask the human first.** Say what the report
would say, in a sentence or two, and file it only if they agree. Offer
`--dry-run` when they want to see the exact body; it prints it without
sending. The command itself doesn't prompt in agent mode, which is why
the asking is yours to do.

Once sent, it prints `{"id", "reference", "receivedAt"}` on stdout. Give
the human the `reference` (`fb-3f2a91c0`). Replies go to the email on
their Fruxon account.

**When to offer it:** when the platform failed (exit 14, or a crash with
`internal_error`) and you've already followed the error's hint and
retried once, or when a command did something other than what its help
or a guide says. File once per distinct problem, not once per attempt.
A 4xx is almost always your own input: read its hint, don't report it.

**What to write:** what you ran, what you expected, and what happened
instead, in a few plain sentences. The CLI attaches the last failed
command itself (its name, error and request id, from the last hour in
this workspace), so you don't need to paste the error. For a crash, pass
the log the envelope names: `--kind bug --crash-log <crash_log>`. Use
`--kind idea` for a missing feature and `--kind docs` for a wrong guide
or help text.

**What never to include:** customer data, conversation content,
credentials or secrets. Fruxon keys are masked by the server anyway.

**When it isn't sent:** exit 10 (not signed in, or the key was refused)
and exit 11 (a server that doesn't take reports yet) mean nothing was
sent; tell the human to email support@fruxon.com. Exit 16 means agent
reports are off on this machine because telemetry is off. One sender may
file 20 reports in a day; past that it exits 1 and says when the next can
go. `--dry-run` prints the exact body without sending it.

## When to load the task guides

The `done` record of a run carries a `record_id`; reading what that run
did is `fruxon-debug-trace`'s job. For the rest:

- **fruxon-build-agent** — authoring loop (draft pull / edit / push /
  test / evaluate / deploy).
- **fruxon-create-integration** — bootstrap a new integration with API
  or Python tools.
- **fruxon-use-integrations** — wire existing tools into an agent.
- **fruxon-debug-trace** — read an execution trace to explain a run
  that failed, hung, or quietly did the wrong thing.
- **sandbox-scenarios** — the scenario file format `agents sandbox
  test` runs.

Each assumes the contract documented here: JSON by default, typed exit
codes, and the error envelope.

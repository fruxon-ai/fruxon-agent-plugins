---
name: fruxon-meet
displayName: Meet Fruxon
description: >
  Orientation to Fruxon — what an agent / revision / definition / integration is,
  and the fruxon CLI's main entry points. Load when starting any task that
  involves authoring or operating Fruxon agents.
---

You are now operating with knowledge of how Fruxon works.

## The core nouns
- **Agent** — a named AI assistant you configure and deploy. Identified
  by a lowercase-snake id (e.g. `research_assistant`). Has metadata and a
  current deployed revision.
- **Revision** — an immutable snapshot of an agent's behavior: its
  definition, parameter schema, integration slots, assets, contacts.
  You create a new revision to change behavior, then deploy it.
- **Definition** — what the agent does: its provider and model, its
  prompts, the tools it may call, and the capability configs (memory,
  knowledge base, consult, escalation, judge, …). An agent is a single
  definition; there is nothing to wire together.
  Its inputs are declared alongside it in `parametersMetadata`.
- **Application** — the container that owns agents and workflows.
  Every agent belongs to exactly one, and `agents create` requires it.
- **Contact** — a named human the agent can reach (notify / ask /
  escalate). The definition declares it in `slots`; a *binding* outside
  the revision says who actually receives — a participant, a roster
  role, or the operator queue. Declared but unbound = the reach-out
  dead-ends at run time; bound to a role nobody holds = the same
  dead-end, wearing a green badge (`fruxon applications roles`).
- **Integration** — a connection to a third-party service (Slack,
  GitHub, Jira, …) carrying credentials. **Tools** are the operations
  that integration exposes; agents pin them per-revision.

## The CLI surface — main entry points

> **`--yes` is the human's confirmation, not yours.** A command below
> marked `--yes` or `--yes-gated` deletes, spends, sends, or changes
> something live: tell the human what it will do and add `--yes` only
> once they agree
> (`fruxon-agent-mode`, "Interactive guards").

```
fruxon describe                        # whole CLI tree as JSON (for AI agents)
fruxon examples [topic]                # curated runnable snippets
fruxon feedback "<what happened>"      # report a CLI problem to Fruxon support (sends it to Fruxon: ask the human first)
fruxon agents list / get / create --application <app>
fruxon agents schema <agent>           # typed parameter metadata
fruxon agents validate <agent> -p k=v  # pre-flight a payload (no execution)
fruxon agents revisions create [--deploy] / deploy / get [--as-draft]
fruxon agents revisions list / deploys <agent>  # which revisions exist, which is live (★), who deployed what
fruxon agents draft pull / push / status / run / evaluate / publish / undo / redo / reset / discard
fruxon agents datasets list <agent>    # the evaluation datasets `draft evaluate --dataset` takes
fruxon agents draft schema             # the draft-body (AgentDraftPayload) JSON Schema — author against it
fruxon agents draft validate <id>      # lint the definition locally, before push
fruxon agents draft run <id> -p key=value  # execute the draft (CLI's one run surface)
fruxon agents activate / deactivate <agent>  # turn traffic on / off; nothing is deleted
fruxon agents delete <agent> --yes     # disable now, purge after 7 days; undo with agents restore <agent>
fruxon agents check <agent>            # audit a deployed agent is wired to run end-to-end (trigger/roster/contacts/refs)
fruxon agents slots list/bind/unbind <agent>  # contacts — the humans notify/ask/escalate reach
fruxon agents executions list <agent>  # past executions, newest-first (find a record id)
fruxon agents executions get|trace|result|tree [<agent>] <record-id>  # one execution: summary | steps | output | spawn tree
fruxon agents topics list <agent>      # the agent's conversation threads (--state/--participant)
fruxon agents topics messages <agent> <topic>  # the actual transcript of one conversation
fruxon agents topics origin <agent> <topic>    # why it was opened — the main-conversation turn behind it
fruxon agents topics sessions <agent> <topic>  # its episodes — why each one ended
fruxon agents inbox <agent>            # the agent's conversations, one row per participant
fruxon agents voice-calls list|get <agent> [<call-id>]  # Talk calls: what was said, replied, and heard
fruxon agents approvals list <agent>   # pending human-in-the-loop approvals a run is blocked on
fruxon agents approvals respond <agent> <id> --approve|--reject  # answer the gate (needs --yes in agent mode)
fruxon agents memory list <agent> --subject <s>  # what the agent remembers (filter by subject/search/scope)
fruxon agents memory forget-subject <agent> <s>  # GDPR-forget a subject (needs --yes in agent mode)
fruxon agents memory reset-sandbox <agent> --yes # wipe what --keep-memory sandbox sessions stored
fruxon agents sandbox open/turn/fire/stream/answer/close  # drive a network sandbox e2e (captures+blocks real sends)
fruxon agents sandbox fork <agent> <message-id> --send --draft --wait  # replay a real bad reply against your draft, same history
fruxon agents sandbox test <file|dir>  # run scenario e2e tests of an agent (exit 0 pass / 1 fail; --junit)
fruxon integrations list / create
fruxon integrations delete custom_<slug> --yes  # a custom integration + its tools; its configs must be deleted first (configs delete)
fruxon integrations connect <integration> --application <app>  # create a config in an Application + mint a link a human types an API key / token / password in, or signs in to (OAuth)
fruxon integrations link-status <integration> <config> <request>  # has the human filled it yet (--wait to block)
fruxon integrations authorize <integration>  # the same, for an integration's OAuth method only
fruxon integrations events <integration>  # event types (+ payload paths) an integration can fire an agent on
fruxon integrations configs list / get / update / publish / delete <integration>  # saved credentials; update edits the draft, publish makes it live
fruxon integrations configs create <integration> --simulated --application <app>  # no credentials yet: sandbox runs answered from a simulated store (configs sandbox schema/generate/import/…)
fruxon tools list <integration> / create
fruxon records types list / get / validate / create / update / delete  # an Application's typed tables; validate checks a definition with no request
fruxon records upsert / list / get / count / sum / delete <type>  # its rows: --create-only, --where 'price<20', --group-by (a DATE or DATE_TIME field per --interval); get --ref TICKET-42 on a numbered type; off in some cells (404)
fruxon records import <type> --file rows.csv --dry-run  # a CSV or JSONL file; every row is checked first, one refused row writes nothing; --column "Header=field"
fruxon records export <type> --where … --out rows.csv  # every matching row as CSV (list stops at 20); import reads it back
fruxon storage upload -f notes.pdf --application <app> -o link  # a file for a record's fruxon.file field: --set file=<link>; it must be that Application's file
fruxon records erase-owner <contact-id> --yes      # a PERSON type's rows are per contact: --owner on upsert/list/count/sum
fruxon records search <type> --query … [--where f=v] [--top-k N]  # a searchable SYNCED type, by meaning; records index status / publish <type> for its index
fruxon records sync run / status / runs / confirm-deletes / dismiss-deletes <type>  # a SYNCED type's syncs; status shows the open hold, confirm-deletes needs --yes in agent mode
fruxon records enrichment set / dry-run / start / status <type>  # an agent fills a type's enriched fields; start, reenrich, retry-failed and off need --yes in agent mode
fruxon assets create/list/get/wait/delete  # the indexed RAG assets an agent's assetConfig attaches; create --file takes an upload or a CreateAssetRequest body (--schema)
fruxon assets list --application <app> [--ownership application|workspace]  # what an Application may use; every row names its owner
fruxon assets replace-file <a> --file …  # new contents for an uploaded file, same id: agents using it read the new file
fruxon assets sync <a> [--document <id>…] [--full --yes] [--wait]  # re-ingest what changed, failed or is missing (after PARTIAL/FAILED)
fruxon assets search/documents/chunks <a>  # what the INDEX holds — distinct from the authored corpus below
fruxon knowledge-bases list / get / create / update  # the authored, reviewable corpus behind a manual_knowledge asset
fruxon knowledge-bases publish <kb>    # the step that makes authored knowledge findable; only PUBLISHED documents travel
fruxon knowledge-bases usage <kb>      # whether agents search it: searches per day, tokens retrieved, found-nothing, who searched
fruxon knowledge-bases notices / notice / post-notice / edit-notice / extend-notice / withdraw-notice <kb>  # time-boxed notices (an outage, a known bug) every agent is given next turn; no publish
fruxon knowledge-bases documents / document / add-document / edit-document <kb>  # the articles themselves
fruxon knowledge-bases review-queue / revisions / evidence <kb>  # what needs a human, who changed what, where it came from
fruxon knowledge-bases review-approve / review-reject <kb> <doc>…  # decide queue drafts as the console does; approve refuses answer-needed placeholders
fruxon knowledge-bases correct <kb> <doc> -i "what is wrong"  # let the editor agent fix it; it MAY decline, which writes nothing
fruxon knowledge-bases consolidate <kb>  # queue a report of near-duplicate clusters; a standalone pass NEVER merges
fruxon knowledge-bases apply <kb> <run> --cluster <id>  # merge the clusters you accepted from that report (--all for every one)
fruxon knowledge-bases propose <kb> <run> --cluster <id>  # have the consolidator DRAFT the merge, writing nothing; then approve --cluster <id> --yes
fruxon knowledge-bases keep-separate <kb> <run> --cluster <id> --note "why"  # a person's "not one article"; writes nothing
fruxon knowledge-bases check-facts <kb> <run> --all  # do copies of a repeated fact agree? disagreeing ones become contradictions
fruxon knowledge-bases contradictions <kb>  # articles that disagree; resolve-contradiction (--align-to/--condition/--archive) or dismiss-contradiction
fruxon knowledge-bases review-summary  # held drafts + open contradictions across every base
fruxon knowledge-bases enable-consolidation <kb> --domain "…" --provider … --model …  # a base without a source needs its own consolidator + editor
fruxon knowledge-bases source list / preview / sync / pause / resume <kb>  # the sources that read history and write articles; a built source lands PAUSED
fruxon agents reply-style import <agent> <exports…> --subject <owner> --yes  # chat exports in, redacted, attached; who is who is checked first
fruxon agents reply-style build <agent> --wait  # learn a draft reply style; status shows its style + substance check (confirm-build when it sampled)
fruxon agents reply-style show / activate <agent> <n> --yes  # read the draft as the agent will; activate reaches customers (revisions:deploy)
fruxon conversation-imports create / get / confirm / conversations  # the imports themselves: preview, roles, what was stored
fruxon agents improvements list / get <agent>  # what reviews of real conversations say should change; --waiting = the cards an admin should decide on
fruxon agents improvements test / compare / results <agent> <card>  # try a card's change in the sandbox, replay past conversations with it, read the tally
fruxon agents improvements approve / dismiss <agent> <card> --yes  # approve deploys the change as a new revision (only on the human's say-so)
fruxon llm-providers list / models <provider>  # LLM providers + exact model ids (don't guess them)
fruxon llm-providers configs list / get / test / publish <provider>  # saved LLM credentials; publish switches every agent on it (--yes-gated)
fruxon llm-providers configs complete <provider> <config> --model M -m TEXT  # one completion on a config, no agent: does the model follow this prompt?
fruxon llm-providers connect <provider> / link-status  # a link the human types the API key into; never ask for it in chat
fruxon metrics list                    # evaluation-metric ids for an LLM judge (judge.rubric.metrics)
fruxon triggers list / create / bind / fire  # autonomy: fire agents on schedule/event/webhook (write surface)
fruxon triggers create --webhook --agent <a> --map email=payload.email  # an outside system POSTs events; its token is issued in the console only (a token cannot mint one)
fruxon triggers events <t> [--source webhook]  # every attempt to fire it: source, outcome, delivery id, why it fired nothing
fruxon agents executions list <agent> --fire-attempt <id>  # the runs one fire queued (a FIRED row's id, or fireAttemptId)
fruxon triggers bind <t> <agent> --acts-for target  # runs act for the person the event names, with their own account
fruxon triggers preview-shape / test-source <t>  # dry-run a work shape: what each stage sends, what the door lists (--count for how much, startFrom for the first after:, FILTERED for what door.skipWhen drops, and each record as door.projection will store it)
fruxon applications ledgers <app>      # every automation in an app at once: finished (30d), waiting, open questions, stuck — find which <t> to open
fruxon triggers ledger funnel / items / cursor <t>  # the work items an automation admitted, what it extracted, what it cost
fruxon triggers ledger passes <t>      # every time it fired: admitted / dispatched / completed / runs / cost per pass
fruxon triggers ledger spend / spend-series / item-series <t>  # what it spent (this period; per day, by agent and part) and what happened to its items per day
fruxon triggers budget list / set / delete <t>  # the automation's own spend limits, across every agent it runs (delete --yes-gated)
fruxon triggers ledger redrive / ignore / settle <t> <item>  # act on a stuck item (--yes-gated)
fruxon triggers ledger redrive-many / ignore-many <t>  # the same over a selection (--id/--stage/--status, confirmed count)
fruxon triggers ledger exclusions <t>   # every reason items were set aside, with counts — the list --ignore-reason is picked from
fruxon triggers ledger redrive-many <t> --ignore-reason "<recorded reason>"  # undo the exclusions one revised instruction made
fruxon triggers ledger batches <t> --open-only  # what it is waiting on a human for; read `delivery` — UNDELIVERABLE means nobody was asked
fruxon triggers ledger batches <t> --answers <batch>     # what a question was answered with: what the person gave beside what was handed back; a form's rows say where they stand and what is saved
fruxon triggers ledger resend-form-link <t> <batch>      # send the person a new link to a form question (messages them; --yes-gated; exits 13/17/18 when it didn't send)
fruxon triggers ledger batches <t> --transcript <batch>  # the conversation it was asked in, read under the agent that owns it
fruxon triggers ledger items <t> --where destination=SKIP  # items by what a stage wrote into `data` (`!=` too, repeatable)
fruxon triggers ledger gathering / batch-runs <t>  # a batch stage: what each group waits on, and the runs over groups (cancel-batch-run, --yes-gated)
fruxon triggers ledger test-stage <t> --stage <id> --item <item> --wait  # run ONE stage in the sandbox; the verdict is what the ledger would do (writes nothing, paid test-budget run)
fruxon triggers ledger test-stage <t> --stage <id> --item <item> --agent-revision <N> --wait  # the same on an agent revision made without --deploy: test it before it ships
fruxon triggers ledger test-stage <t> --stage <ask> --item <item> --answer <value>  # an ASK stage: the reply a person would send (--reply for prose); no agent runs
fruxon triggers ledger test-stage <t> --execution <run> --wait  # replay a real run at its stage, on the data it was handed (the control run)
fruxon agents draft run <agent> --replay <run> [--stages stages.json]  # the same replay on the agent's draft, under the stage's contract
fruxon triggers ledger walk <t> --item <item> --answer <ask>=<value> --yes  # chain stage tests through the shape; stopped.code says where a real pass stops (walk-steps / stage-test / cancel-stage-test)
fruxon triggers set-stages <t> --file + triggers revisions list / restore  # edit a work shape, and undo it
fruxon participants list / create / enable / disable / delete  # agent-network participants (--yes-gated delete)
fruxon escalations policy / set-policy <agent>  # who a hand-off reaches: the desk's operators and working hours
fruxon escalations desks list|create|attach    # make an escalation desk and attach it to a channel or 'other'
fruxon escalations operators list|candidates|add|remove  # who a desk may page (internal people only; --yes-gated remove)
fruxon working-hours list / create / update <id>  # schedules a desk follows (not the agent's own hours — those go in its prompt)
fruxon applications list / get / roles # the container that owns agents; `roles` = who holds each roster role
fruxon applications create --name N    # a new, empty Application; `delete <id> --yes` archives an empty one
fruxon applications entry-points list [<app>]  # how inbound reaches an agent; no <app> = every claimed address
fruxon applications entry-points connect/attach/move/disconnect <app>  # wire a doorway (connect registers the provider webhook where it can)
fruxon applications entry-points get <entry-point>  # one doorway; the Application is optional for a claimed address
fruxon applications entry-points update <app> <ep> --unknown-senders PROVISION  # how this channel treats strangers
fruxon applications update <app> --unknown-senders PROVISION  # the Application-wide default
fruxon access-requests list / approve / reject  # senders a REQUEST_ACCESS channel is holding (no answer until approved)
fruxon integrations configs webhook generate|rotate|apply|inspect|remove <integration> <config>  # the provider webhook (Telegram)
fruxon environments list / get / create / update / archive  # end-customer environments (slugs runs attribute to)
fruxon capabilities list / create / update / delete  # consult-routing vocabulary
fruxon participants bind / roster <p> <agent> + fruxon agents roster <agent>  # consult wiring
fruxon consult-pins list / create / delete  # deterministic capability→participant overrides
fruxon dashboards list / get / create / update / evaluate [--file] [--filter] / filter-values / generate --application <app>  # widgets over records, automations' work ledgers, runs and spend; an Application opens on its dashboards
fruxon guides list / show <id>         # this catalog — CLI playbooks
fruxon init [--agent <id>]             # write the Fruxon block into this repo's AGENTS.md (offline)
fruxon skills list / show / add / create / update / delete / generate <integration>  # an integration's skill templates
fruxon completion {bash|zsh|fish}      # shell completion script
```

## The schema-first principle
Two layers of "schema" — use the right one for the job:

- **Request-body schema** — for write commands taking `--file` (`agents
  create`, `revisions create`, `integrations create`, …), pass `--schema`
  to print the JSON Schema for the body, sourced from the OpenAPI spec of
  the workspace's own host (cached on disk for an hour). Use before
  authoring a body.
- **Agent parameter schema** — for the parameters a deployed agent
  expects, run `fruxon agents schema <agent>`. Returns names, types,
  required flags, single-select options, defaults. Use before
  constructing a `fruxon agents draft run` payload, and pair with `fruxon
  agents validate <agent> -p key=value` to pre-flight without burning an
  execution slot.

Don't guess; discover.

## When to load other Fruxon guides
Run `fruxon guides show <id>`:
- **fruxon-agent-mode** — the CLI's machine contract: typed exit
  codes, the error envelope, `--yes` guards, and the JSON / NDJSON
  output shapes. Load it when a command fails or refuses, or when you
  parse a stream.
- **fruxon-build-agent** — the build-an-agent loop end-to-end.
- **fruxon-create-integration** — bootstrapping a brand-new
  integration (with API or Python tools) from scratch.
- **fruxon-use-integrations** — wiring already-existing tools
  into an agent.
- **fruxon-debug-trace** — working out why a run did what it did,
  from its execution trace.
- **fruxon-build-dashboard** — an Application's dashboards: the widget
  and source reference (records, an automation's work ledger by stage,
  reason or data value, runs and spend), and the preview-before-create
  loop with `fruxon dashboards evaluate --file`.
- **sandbox-scenarios** — the file format `agents sandbox test` runs:
  setup, steps, responders, assertions, and which revision to run.

## Guides vs skills (don't conflate)
- **Guides** (`fruxon guides`) — local CLI-driver playbooks, shipped
  in the SDK wheel, no auth, no network. This file is one. They tell
  *you* (or an LLM) how to drive the CLI.
- **Skills** — a Fruxon *product* feature. A skill (instructions +
  tools) is part of an agent revision: a step's `skills` holds each one
  whole, and the agent loads it on demand at execution time. Reusable
  ones are kept as templates in an integration's catalog (`fruxon skills
  list <integration>`, authored with `fruxon skills create` / `update`)
  and copied into a draft — editing a template changes no agent. Some
  integrations come with read-only templates Fruxon wrote (`author:
  FRUXON`), ready to copy.

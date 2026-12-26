---
name: fruxon-build-dashboard
displayName: Build a Fruxon Dashboard
description: >
  Build, read and change an Application's dashboards via the CLI: learn
  the Application's record types and automations, write a dashboard from
  the closed widget list, preview its numbers without saving, then keep
  it. Also covers reading what a dashboard shows and having a model draft
  one. Load when the user asks for a dashboard, a KPI, "how is this app
  doing", or to explain the numbers on one.
---

You are now building or reading a Fruxon dashboard.

A dashboard belongs to one **Application** and shows numbers about the
work its agents do: the records they keep, the items their automations
take in and finish, what the runs cost. It is a short list of widgets,
each one of a **closed set of kinds**, each reading one of a **closed set
of sources**. There is no query language and no free-form SQL: if a
number cannot be said with the pieces below, a dashboard cannot show it.

Nothing a dashboard shows is stored on it. Every view runs its widgets
again, **as the person viewing**: a widget over a record type they may
not read comes back `FORBIDDEN` for them while it works for the owner.

> Dashboards read records, so they are off where records are off: every
> `fruxon dashboards` command answers `404` there, the same as
> `fruxon records`.
>
> **`--yes` is the human's confirmation, not yours.** `fruxon dashboards
> delete` asks first; tell the human what it removes and add `--yes` only
> once they agree (`fruxon-agent-mode`, "Interactive guards").

## Workflow

1. **Find the Application.** Every command takes `--application <id>`;
   without it the CLI uses the workspace's default one.

   ```bash
   fruxon applications list
   fruxon dashboards list --application <app>
   ```

   An Application holds at most **10** dashboards.

2. **Learn what it can show.** A widget may only name record types,
   fields, options and automations that exist, spelled exactly.

   ```bash
   fruxon records types list --application <app> -o json
   fruxon records types get <type> --application <app> -o json   # fields, kinds, options
   fruxon triggers list -o json                                   # automations: a LEDGER source's triggerId
   ```

   From a type, note each field's `key`, `kind` and `options`, and its
   `scope`: a `PERSON` type keeps each person's own records. `groupBy`
   takes a `CHOICE`, `MULTI_CHOICE`, `YES_NO` or `TEXT` field, a reference
   to contacts, or `ownerId` on a `PERSON` type; `sumField` a `NUMBER`
   field; a `REACHED` event a `CHOICE` or `YES_NO` field and one of its
   options. A **sensitive** field can never be grouped, summed or
   filtered on.

3. **Write the body** to a file (the reference is below):

   ```json
   {
     "name": "Partners",
     "range": "THIS_MONTH",
     "widgets": [
       { "kind": "NUMBER", "title": "Signed this month", "width": 4,
         "source": { "kind": "RECORD_EVENTS", "typeKey": "partner", "event": "REACHED",
                     "field": "stage", "value": "Signed" } },
       { "kind": "GOAL", "title": "Toward 8 a month", "width": 4,
         "goal": { "count": 8, "period": "MONTH" },
         "source": { "kind": "RECORD_EVENTS", "typeKey": "partner", "event": "REACHED",
                     "field": "stage", "value": "Signed" } },
       { "kind": "BREAKDOWN", "title": "By stage", "width": 6, "chart": "DONUT",
         "source": { "kind": "RECORDS", "typeKey": "partner", "groupBy": "stage" } },
       { "kind": "RECORD_LIST", "title": "Biggest open deals", "width": 12,
         "source": { "kind": "RECORDS", "typeKey": "partner", "where": ["stage!=Signed"],
                     "orderBy": "value desc", "limit": 10, "fields": ["name", "stage", "value"] } }
     ]
   }
   ```

4. **Preview it.** This runs every widget against the real data and
   stores nothing. Fix what it reports and run it again.

   ```bash
   fruxon dashboards evaluate --file dashboard.json --application <app> -o json
   ```

   The CLI checks the body's shape before any request (unknown keys,
   values outside a closed list, limits) and lists every problem at once.
   The server then checks the widgets against the Application and answers
   `400 dashboard_invalid` naming the first one that does not fit.

5. **Keep it.**

   ```bash
   fruxon dashboards create --file dashboard.json --application <app> -o id
   fruxon dashboards create --file dashboard.json --application <app> --default   # the one the console opens
   ```

6. **Change it later.** `update` reads the dashboard, merges what you
   pass and writes it back; `--replace` sends the file as the whole
   dashboard.

   ```bash
   fruxon dashboards get <dashboard> --application <app> -o json > dashboard.json
   # edit dashboard.json; it is sent back as it is (id and timestamps are dropped)
   fruxon dashboards update <dashboard> --file dashboard.json --replace --application <app>
   fruxon dashboards update <dashboard> --name "Partners (weekly)" --range THIS_WEEK --application <app>
   ```

   `widgets` is a list, so a merge replaces it whole: to change one
   widget, send the whole list. Keep the `id` of each widget you keep.

## Reading a dashboard

```bash
fruxon dashboards get <dashboard> --application <app>          # its widgets: kind, source, width
fruxon dashboards evaluate <dashboard> --application <app>      # their numbers, over its own range
fruxon dashboards evaluate <dashboard> --range LAST90_DAYS --application <app> -o json
fruxon dashboards evaluate <dashboard> --from 2026-11-01 --to 2026-12-01 --application <app> -o json
fruxon dashboards evaluate <dashboard> --owner <contact id> --application <app>   # one person's numbers
fruxon dashboards evaluate -f draft.json --owner <contact id> --application <app> # a draft, as one person
fruxon dashboards evaluate <dashboard> --filter stage=Signed --application <app>  # one of its filters set
fruxon dashboards filter-values <dashboard> stage --application <app>             # what a filter can be set to
```

`--owner`, on a stored dashboard or a draft, narrows every widget over a `PERSON`
type to that person's records. Below the type's `allRowsRole` such a widget
is `FORBIDDEN`, unless the contact is your own. Any other widget still
shows the whole Application, and its result carries `"owner": false`.

`--filter field=value` sets one of the filters the dashboard offers (its
`filters`, below); repeat it for another. Left out, a filter takes its
default; `--filter field:any` clears the default. The answer's `filters`
says the value each one was evaluated with. A widget whose records do not
hold a chosen filter's field still shows everything, and its result names
the filter in `"unfiltered": ["stage"]`: read that before comparing two
widgets. `filter-values` lists a filter's values with how many records you
can read hold each now (a choice field's options, `true` / `false`, or a
text field's 25 most frequent). A draft (`-f`) is evaluated with its
filters' defaults and takes no `--filter`.

`evaluate -o json` answers:

```json
{ "range": "THIS_MONTH", "from": 1764540000000, "to": 1765843200000,
  "timeZone": "Asia/Jerusalem",
  "widgets": { "<widget id>": { "status": "OK", "data": { ... } } } }
```

`from` / `to` are Unix milliseconds, `to` exclusive; `from` is a midnight
in `timeZone` (left out: UTC). A widget the range
does not move says what it covers instead in `period`: `NOW` (a RECORDS
source without `dateField`; a LEDGER BREAKDOWN without a `metric`; a
LEDGER's items as they stand) or
`TODAY` / `THIS_WEEK` / `THIS_MONTH` (a GOAL). Each widget's `status`:

| Status | Meaning | What to do |
|--------|---------|------------|
| `OK` | `data` holds its numbers | — |
| `FORBIDDEN` | the viewer may not read what it reads (a type's read role, or a scope) | nothing is wrong with the widget; someone else sees it |
| `STALE` | it no longer fits the Application: a type, field, option or automation it names is gone | `reason` says what; fix or remove the widget |
| `ERROR` | it failed this time | `reason`; evaluate again |

`data` takes one shape per kind. Every number carries a `unit`: `COUNT`,
`USD`, `HOURS`, `RATIO`, `DURATION_MS` or `CREDITS`. A widget that sums a
records field (`sumField`) also carries `fieldUnit`, that field's `unit`
label (`kcal`, `USD`) when it has one, while `unit` stays `COUNT`.

| Kind | `data` |
|------|--------|
| NUMBER | `value`, `unit`, `count`, `previous` (the same length of time just before), `series` |
| BREAKDOWN | `groups[]` (`value`, `label`, `count`, `sum`), `truncated`, `count`, `sum`, `unit` (usage by agent only); a ledger stage's `label` is its display name, a missing data value is `null`, an object or list is `{}`; an agent's `value` is its id and `label` its name, and so is a person's by `ownerId` (25 largest) |
| TREND | `bucketMs`, `unit`, `buckets[]` (`from`, `to`, `count`); over RECORDS with `sumField`, each bucket's `count` is the sum |
| GOAL | `count`, `goal`, `period`, `from`, `to` (the day, week or month, not the dashboard's range); over RECORDS with `sumField`, `sum` is what the goal is measured against and `count` the records it covers |
| RECORD_LIST | `fields`, `records[]` (`id`, `key`, `fields`, `masked`), `totalCount`; an `ownerId` column holds the person's name |
| FUNNEL | `steps[]` (`key`, `label`, `count`); a stage step adds `open`, `finished`, `setAside`, `dead`; a records funnel's first step is `records` and each value step adds `open` (the records holding that value now) |
| ITEM_LIST | `fields`, `items[]` (`id`, `itemKey`, `label`, `stageId`, `stageLabel`, `status`, `admittedAt`, `fields`), `totalCount` |
| SCORECARD | `rows[]`, each a NUMBER's result |

A RECORD_LIST masks the fields the viewer may not see (`masked` names
them); it never leaves the row out.

## The reference

### Dashboard

| Key | |
|-----|--|
| `name` | required, at most 80 characters |
| `description` | at most 500 |
| `range` | `LAST7_DAYS`, `LAST30_DAYS` (default), `LAST90_DAYS`, `THIS_WEEK`, `THIS_MONTH` |
| `isDefault` | the one the console opens; one per Application |
| `audience` | `APPLICATION` (default) or `OWNER`: a dashboard for each person, over their own rows. Left out on update, merged or `--replace`: unchanged (the server keeps it). See below |
| `filters` | at most 3 filters a reader chooses, each `{"field", "label"?, "default"?}`. See below |
| `widgets` | at most 16, shown in order |

### Widget

| Key | |
|-----|--|
| `id` | optional; kept across edits so links and order survive |
| `kind` | one of the kinds below |
| `title` | at most 120 characters, in the user's language |
| `width` | `3`, `4`, `6`, `8`, `9` or `12` columns of a 12-column grid; 8 + 4 and 9 + 3 share a row |
| `source` | what it reads (not on SCORECARD or TEXT) |
| `chart` | BREAKDOWN: `BAR` or `DONUT`; SCORECARD: `TILES` draws its rows side by side, a strip of headline numbers in one card |
| `goal` | GOAL only: `{ "count": 1–1000000, "period": "DAY" \| "WEEK" \| "MONTH" }`; with a RECORDS `sumField`, `count` is the sum to reach |
| `text` | TEXT only, at most 2000 characters |
| `good` | NUMBER: `UP` or `DOWN`, which way is better when it is not the obvious one. GOAL: `DOWN` makes the goal a ceiling to stay under (calories a day). TREND, only with `target`: `DOWN` makes the target a limit, `UP` a floor |
| `target` | TREND only: a number above 0, in the trend's own unit (`2000` on calories per day). The console draws it across the bars and colours the days on its wrong side. It is one day's value: over a range of more than 31 days the bars are weeks, and the console names it without drawing it. Give `good` with it: left out, it is `UP`, a floor |
| `markDeploys` | TREND only: `true` adds `markers` (each `{ at, agentId, agentName, revision }`), the successful deploys of the Application's agents in the range. Needs `revisions:read`; without it the trend comes back unmarked |
| `rows` | SCORECARD only, 1–8 of `{ "title", "source", "target"?, "good"? }`; `source` is any a NUMBER reads, `target` in the row's own unit |

### Kinds

| Kind | Shows | Reads |
|------|-------|-------|
| `NUMBER` | one number over the range, beside the period before it | RECORDS, RECORD_EVENTS, LEDGER, AGENT_USAGE, AUTOMATIONS, WORK_COVERED, COST_PER_OUTCOME, RATIO |
| `BREAKDOWN` | a count or sum per group | RECORDS with `groupBy`, LEDGER with `groupBy`, or AGENT_USAGE with `"groupBy": "agent"` |
| `TREND` | a count per day across the range (a median, or `percentile`, for CYCLE_TIME and ANSWER_TIME); a LEDGER trend may `splitBy` stage; over RECORDS, the records per day of a `DATE` or `DATE_TIME` field, or their `sumField` summed | RECORDS (with a `DATE` or `DATE_TIME` `dateField`), RECORD_EVENTS, LEDGER, AGENT_USAGE |
| `GOAL` | progress today, this week or this month toward `goal` | RECORDS (with a `DATE` or `DATE_TIME` `dateField`), RECORD_EVENTS, LEDGER |
| `RECORD_LIST` | a short table of records | RECORDS |
| `FUNNEL` | of the items an automation took in during the range, how many reached each stage (a terminal stage counts the items that landed there), and finished; each stage step also says how many of them are there now `open`, `finished`, `setAside` or `dead`. Or, of the records a RECORDS source counts, how many got as far as each value of a choice field | LEDGER with only `triggerId`, or RECORDS with `field` and `steps`? |
| `SCORECARD` | headline numbers, each against its target | `rows`, no source |
| `ITEM_LIST` | an automation's newest items, each opening the item; not in a workspace that protects its data | LEDGER, no `metric` |
| `TEXT` | a note | `text`, no source |

### Sources

A source takes only the keys listed for it.

- **RECORDS** — the records, as they are now or as of the range.
  `{ "kind": "RECORDS", "typeKey", "where"?, "groupBy"?, "sumField"?, "per"?, "divideBy"?, "dayLimit"?, "orderBy"?, "limit"?, "fields"?, "dateField"?, "field"?, "steps"? }`
  - `dateField`: what the range applies to. `"createdAt"` counts or lists only the records created in
    the range; a `DATE` or `DATE_TIME` field's key, only the records dated in it. Left out, the widget reads every
    record as it stands now, and the range does not move it. Set `"createdAt"` for what came in over a
    period (new requests, issues this month); leave it out for what stands now (open requests, the backlog).
    A TREND, a GOAL and `per` read the records' days from a `DATE` or `DATE_TIME` field and refuse `createdAt`.
    A `DATE_TIME` falls on the day it is in the zone the dashboard counts its days in: the person's when it
    is evaluated for one person, else the workspace's.
  - `where`: a list of filters, all of which must hold: `field=value`, `!=`, `>`, `>=`, `<`, `<=`, or
    `field:empty` / `field:not_empty`, on the type's field keys. A `DATE` or `DATE_TIME` field also takes
    a day counted from today, read each time the widget is: `due<today` (late), `opened<today-60`,
    `due<=today+14`. Use it rather than a fixed date, which is right only on the day it is written.
  - `groupBy`: BREAKDOWN only, and required there. A reference to contacts names each contact. A record of a
    `MULTI_CHOICE` field, or of a list of contacts, is in the group of each value it holds, so the groups can
    add up to more than the records (`overlapping` in the result): give it no `"chart": "DONUT"`, which is
    refused. On a `PERSON` type, `"ownerId"` groups by person, each
    named. It names people, so a reader below the type's `allRowsRole` gets `FORBIDDEN`, and so does one
    without originals in a workspace that protects its data. The same holds for `"ownerId"` in `fields`.
  - `sumField`: NUMBER, BREAKDOWN, TREND or GOAL; sums that NUMBER field instead of counting.
  - `per`: `DAY` or `WEEK`, NUMBER with `sumField` and a `DATE` or `DATE_TIME` `dateField`: the sum's average per day
    (week). `divideBy` says which days divide: `RECORDED` (default) the days holding a record, so a day
    nobody logged is no day (a diary); `ALL` every day of the range up to now, so an empty day is a zero
    (revenue, output). Either way only whole days (weeks) count while the range holds one: today, still
    filling, is left out until it is over. A range that is only today, or whose whole days hold nothing
    with `RECORDED`, shows today as it stands, so a diary's first day is not blank. With `RECORDED` and
    nothing at all in the range there is no `value`.
  - `dayLimit`: 0 or more, with `per: DAY` (no `divideBy`; `sumField` optional): instead of the average,
    the number of days in the range whose sum (or, with no `sumField`, record count) went **over** it,
    "days over 2,000 kcal". `previous` and `series` follow. Today counts as soon as it is over; a day
    nobody logged is not over. Not `limit`, which caps a RECORD_LIST's rows.
  - `orderBy` (`"value desc"`), `limit` (1–25, default 10), `fields` (at most 10; `ownerId` on a `PERSON`
    type for who each record belongs to): RECORD_LIST only.
  - `field`, `steps`: FUNNEL only, and `field` is required there. `field` is a `CHOICE` field (not
    sensitive); `steps` is 2–10 of its options in funnel order. Left out, the steps are all its options in
    their order, which needs 2 to 10 of them. A record counts at every step up to the furthest it ever
    reached, read from its value and its change log, so the steps only fall. A value left out of `steps`
    (Lost) is an exit: a record that ended there counts as far as it got first. A choice field takes no
    new option once created, so list every stage, exits too, when the type is made.
    `{ "kind": "FUNNEL", "title": "How far deals got", "width": 6, "source": { "kind": "RECORDS", "typeKey": "deal", "field": "stage", "steps": ["new", "qualified", "proposal", "won"] } }`
- **RECORD_EVENTS** — things that happened to records during the range.
  `{ "kind": "RECORD_EVENTS", "typeKey", "event": "CREATED" }`, or
  `{ "kind": "RECORD_EVENTS", "typeKey", "event": "REACHED", "field", "value" }`
  (`value` is one of the field's options, or `"true"` / `"false"` for YES_NO).
  Either may set `minutesSaved` (1–2400): the minutes of human work one
  occurrence stands for. Set it only when the user says how long the work takes.
- **LEDGER** — an automation's items. `{ "kind": "LEDGER", "triggerId", "metric", "stage"?, "percentile"?, "splitBy"? }`
  - `metric`: `ADMITTED`, `FINISHED`, `SET_ASIDE`, `DEAD`.
  - `CYCLE_TIME` (NUMBER or TREND): the median time to finish an item; `percentile` (50–99) reads
    another, such as `90` for the slow tail.
  - `STUCK` (NUMBER only): open items longer than `stuckAfterHours` (1–720, required) in one stage.
  - The questions the automation put to people (an ask stage's forms), each narrowed by `stage` to the
    questions asked there:
    - `FORMS_OPEN` (NUMBER only): questions waiting for an answer now.
    - `ANSWER_TIME` (NUMBER or TREND): the median time from asking to the answer, of the questions answered
      in the range; takes `percentile` as `CYCLE_TIME` does.
    - `FORMS_UNANSWERED` (NUMBER or TREND): questions that expired or were cancelled unanswered in the range.
      A question cancelled before it was sent does not count.
  - `splitBy: "stage"` (TREND of `FINISHED`, `SET_ASIDE` or `DEAD`): `series`, one per stage the items moved
    from (for `FINISHED`, the stage they finished from; at most 8, the rest summed as `other`); `buckets` stay
    the total. Not with `stage`.
  - A NUMBER may give `statuses` (`READY`, `CLAIMED`, `WAITING`, `FAILED`) instead of a metric: the items waiting there now.
  - An ITEM_LIST takes no metric: `stage`?, `statuses`? (any item status, `DONE`, `IGNORED` and `DEAD` too),
    `fields`? (at most 10 `data.<key>` paths, the values shown per item) and `limit` (1–25, default 10). It shows
    the items as they stand now, newest first.
  - `stage`: one stage id of the automation's work shape (`fruxon triggers get <t>`). A move counts at the
    stage the item was at when it moved, so `FINISHED` counts the stage it finished from: the last process
    stage it worked in, not the Done stage it lands on. With items that pass `file` and land at the Done
    stage `filed`, `FINISHED` + `"stage": "file"` is the items filed; `"stage": "filed"` counts nothing. To
    count what sits at a Done stage, group by `"stage"` without a metric, or list it (ITEM_LIST with
    `"stage": "filed"`). It narrows `FINISHED` / `SET_ASIDE` / `DEAD`, `CYCLE_TIME` (items that finished from there, as `FINISHED` counts them), `STUCK` and
    `statuses` (items now there). Not with `ADMITTED` (every item is admitted at the first stage) or a FUNNEL.
  - A BREAKDOWN gives `groupBy`, and an optional `metric` to count the moves over the range instead of the
    items as they stand now:

    | `groupBy` | Without `metric` (`NOW`) | `metric` over the range |
    |-----------|--------------------------|-------------------------|
    | `"status"` | items per status | — |
    | `"stage"` | items per stage, Done stages included | `FINISHED`, `SET_ASIDE`, `DEAD`: per stage they moved from |
    | `"ignoreReason"` | items set aside, per reason | `SET_ASIDE` |
    | `"data.<key>[.<key>…]"` | items per value of that data key (≤5 keys deep) | `ADMITTED`, `FINISHED`, `SET_ASIDE`, `DEAD` |

    A reason shaped `token:rest` counts under `token`, so every `duplicate_of:<id>` is one `duplicate_of`
    group. A data value counts as stored: an object or list is one `{}` group, a missing one `null`. At
    most 25 groups come back, largest first, with `truncated`. Any grouping but `stage` may take `stage`.
  - GOAL takes only `ADMITTED`, `FINISHED`, `SET_ASIDE` and `DEAD`.
- **AGENT_USAGE** — the Application's runs.
  `{ "kind": "AGENT_USAGE", "metric": "RUNS" | "FAILED_RUNS" | "COST_USD" | "CREDITS" }`. `CREDITS` is what
  the production work drew, as the Overview quotes it (a review's charge included). A BREAKDOWN gives
  `"groupBy": "agent"`: per agent, runs and failed runs as `count`, spend and credits as `sum` with the
  agent's runs as `count`. An agent's own credits leave out review charges, so they can add up to a little
  less than the Application's `CREDITS` number. Needs `executions:read`.
  `"agentId"` (not on a BREAKDOWN) narrows it to one of the Application's agents: its runs, spend and
  credits alone, and a `markDeploys` trend marks only its deploys. `fruxon agents list` gives the ids.
- **WORK_COVERED** — the human work the agents covered, from the
  `minutesSaved` on the dashboard's RECORD_EVENTS widgets or rows.
  `{ "kind": "WORK_COVERED", "metric"?: "HOURS" | "VALUE_USD" | "ROI" }`.
  `HOURS` is the default; `VALUE_USD` and `ROI` (that value over the
  spend) need `hourlyValueUsd` (1–10000), what an hour of the work is
  worth. NUMBER only, and only on a dashboard that sets `minutesSaved`
  somewhere.
- **COST_PER_OUTCOME** — spend per outcome. NUMBER only.
  `{ "kind": "COST_PER_OUTCOME", "triggerId", "stage"? }` (per finished item; with `stage`, per item finished from there), or
  `{ "kind": "COST_PER_OUTCOME", "typeKey", "event", "field"?, "value"? }` (per record event, as RECORD_EVENTS).
  Either may set `"agentId"`: one agent's spend divided, not the whole Application's.
- **AUTOMATIONS** — every automation of the Application together, so one
  added later is counted too. `{ "kind": "AUTOMATIONS", "metric" }`:
  `FINISHED` (in the range), or as they stand now `IN_PROGRESS`, `WAITING`,
  `NEEDS_ATTENTION` (failed, waiting for someone), `SET_ASIDE`, `FORMS_OPEN`.
  NUMBER, or a BREAKDOWN with one group per automation.
- **RATIO** — one figure divided by another over the same range.
  `{ "kind": "RATIO", "numerator": <source>, "denominator": <source> }`.
  Each side is a whole NUMBER source (RECORDS, RECORD_EVENTS, LEDGER,
  AGENT_USAGE or AUTOMATIONS) with its own filters and fields; the RATIO
  takes no other key. It reads in the numerator's unit per one of the
  denominator's, and shows nothing when the denominator is 0. NUMBER or a
  scorecard row only. No side may be a RATIO, COST_PER_OUTCOME or
  WORK_COVERED, or set `minutesSaved`. On an OWNER dashboard both sides
  follow the person.

  Protein per calorie, from a `meal` type with `protein` (g) and `calories` (kcal):

  ```json
  { "kind": "NUMBER", "title": "Protein per kcal", "width": 4,
    "source": { "kind": "RATIO",
                "numerator":   { "kind": "RECORDS", "typeKey": "meal", "dateField": "date", "sumField": "protein" },
                "denominator": { "kind": "RECORDS", "typeKey": "meal", "dateField": "date", "sumField": "calories" } } }
  ```

  It reads as grams per kcal (0.05, say): there is no constant to scale it
  by, so title it for what it shows. Runs per meal is
  `{ "kind": "AGENT_USAGE", "metric": "RUNS" }` over
  `{ "kind": "RECORD_EVENTS", "typeKey": "meal", "event": "CREATED" }`.

### Example: a ledger with an ask stage and two ends

An intake automation whose items pass `inbox` → `ask` (a form to a person) → `file`, and land at the
Done stage `filed`, or at `needs_review` when the person flags one at `ask`; some are set aside as
duplicates. A finish counts at the stage it finished from (`file` or `ask`), so the finished widgets
narrow to `file`, and "Where items are now" groups without a metric to show the Done stages.

```json
{ "name": "Intake", "range": "LAST30_DAYS",
  "widgets": [
    { "kind": "NUMBER", "title": "Filed", "width": 3,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "metric": "FINISHED", "stage": "file" } },
    { "kind": "NUMBER", "title": "Waiting on a person", "width": 3,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "statuses": ["WAITING"], "stage": "ask" } },
    { "kind": "NUMBER", "title": "Slowest tenth", "width": 3,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "metric": "CYCLE_TIME", "percentile": 90 } },
    { "kind": "NUMBER", "title": "Cost per filed item", "width": 3,
      "source": { "kind": "COST_PER_OUTCOME", "triggerId": "<trigger id>", "stage": "file" } },
    { "kind": "BREAKDOWN", "title": "Where items are now", "width": 6, "chart": "DONUT",
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "groupBy": "stage" } },
    { "kind": "BREAKDOWN", "title": "Why items were set aside", "width": 6,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "groupBy": "ignoreReason", "metric": "SET_ASIDE" } },
    { "kind": "NUMBER", "title": "Time to answer", "width": 3,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "metric": "ANSWER_TIME", "stage": "ask" } },
    { "kind": "NUMBER", "title": "Questions left unanswered", "width": 3,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "metric": "FORMS_UNANSWERED", "stage": "ask" } },
    { "kind": "TREND", "title": "Finished, by the stage they finished from", "width": 6, "markDeploys": true,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "metric": "FINISHED", "splitBy": "stage" } },
    { "kind": "FUNNEL", "title": "Where items stop", "width": 12,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>" } },
    { "kind": "ITEM_LIST", "title": "Waiting for an answer", "width": 12,
      "source": { "kind": "LEDGER", "triggerId": "<trigger id>", "stage": "ask", "statuses": ["WAITING"],
                  "fields": ["data.customer.name", "data.amount"], "limit": 10 } }
  ] }
```

Preview it with `fruxon dashboards evaluate --file intake.json`.

### Example: sums over time (a food diary)

A personal `meal` type with a `date` (`DATE`) and `calories` (`NUMBER`,
`"unit": "kcal"` on the field, so every widget that sums it says kcal):

```json
{ "name": "Nutrition", "range": "LAST7_DAYS",
  "widgets": [
    { "kind": "GOAL", "title": "Today", "width": 4, "good": "DOWN",
      "goal": { "count": 2000, "period": "DAY" },
      "source": { "kind": "RECORDS", "typeKey": "meal", "dateField": "date", "sumField": "calories" } },
    { "kind": "NUMBER", "title": "A day, on average", "width": 4,
      "source": { "kind": "RECORDS", "typeKey": "meal", "dateField": "date", "sumField": "calories",
                  "per": "DAY" } },
    { "kind": "NUMBER", "title": "Days over 2,000", "width": 4, "good": "DOWN",
      "source": { "kind": "RECORDS", "typeKey": "meal", "dateField": "date", "sumField": "calories",
                  "per": "DAY", "dayLimit": 2000 } },
    { "kind": "TREND", "title": "Calories per day", "width": 12, "target": 2000, "good": "DOWN",
      "source": { "kind": "RECORDS", "typeKey": "meal", "dateField": "date", "sumField": "calories" } } ] }
```

The average divides by the days with a meal logged (`divideBy` left out,
`RECORDED`): a day nobody logged is not a day of no food. Today joins it
once it is over, so a breakfast logged this morning does not halve it;
on a diary's first day, today is all it shows. Days are the
dates the records hold, so the agent that files them should date each
one in the person's own time zone.

### A dashboard for each person (`audience: OWNER`)

An `OWNER` dashboard shows each person their own rows only: a member who
may read every row picks whose to see, anyone else sees their own. It is
the one a person can later be sent a link to. Its rules:

- every widget is a TEXT, or reads a **personal** type's `RECORDS` or
  `RECORD_EVENTS`; a scorecard's rows likewise. Ledger, usage, automation,
  work-covered and cost sources are the whole Application's and refused;
- nothing that names someone else: no `"groupBy": "ownerId"`, no `ownerId`
  in a list's `fields`;
- a RECORD_LIST names its `fields` (left out, it would show the type's
  first five, sensitive or not), none of them sensitive; no `markDeploys`;
- never the default, and at most one per Application
  (`409 dashboard_owner_exists`).

The CLI checks the shape locally; whether the type is personal and a field
sensitive is the server's check (`400 dashboard_invalid` names the widget).
The food diary above is one as it stands:

```bash
fruxon dashboards create -f nutrition.json --name "My week" --audience OWNER
```

### Filters a reader chooses (`filters`)

A dashboard may offer up to three filters, so one dashboard serves every
repository, stage or customer instead of a copy per value:

```json
"filters": [
  { "field": "stage", "label": "Stage", "default": "Signed" },
  { "field": "repo" }
]
```

- `field` is a record field's key: a `CHOICE`, `YES_NO` or `TEXT` field,
  not sensitive, on at least one type the widgets read, and the same kind
  on every type that has it. Not a number, date or reference field.
- `label` (at most 40 characters) names the picker; left out, the field's
  own label. `default` (text; `"true"` / `"false"` for yes/no) is the value
  the dashboard opens on; left out, it opens on everything.
- A chosen value narrows every `RECORDS` and `RECORD_EVENTS` widget whose
  type holds the field, the change log by the record's value now. Ledger,
  usage, automation, work-covered and cost widgets are never narrowed.
  A widget a filter does not reach keeps showing everything and says so
  (`unfiltered`), so put the fields the dashboard is about on its types
  rather than filtering half of it.
- A widget's own `where` plus the filters that reach its type is at most
  10 clauses.
- On update, `filters` left out keeps the stored ones; `"filters": []`
  removes them.
- A shared link's reader is offered only yes/no fields and choices held to
  their options, never a text filter.

The CLI checks the shape locally (keys, count, lengths, a field named
twice); whether the field exists and fits is the server's check
(`400 dashboard_invalid`, `filters[0]: …`). Preview with `evaluate -f`:
the draft runs with each filter's `default`.

### Laying it out

Lead with what the user cares about most: headline NUMBER and GOAL
widgets first (width 3 or 4, or one SCORECARD with `"chart": "TILES"` at 12
for a strip of them), then BREAKDOWN, TREND, FUNNEL and SCORECARD (6, or 8
beside a 4), then RECORD_LIST and ITEM_LIST (12). A row is 12 columns. Fewer,
well-chosen widgets beat many.

## Having a model draft one

`generate` asks a model to draft a dashboard from a sentence. It runs on
one of the workspace's **own** LLM configs (a Fruxon-hosted provider is
refused) and shows the model the Application's shape: the types you may
read, their fields and options, the automations' names. Never a record.
The draft is checked like a create, and a refused answer goes back to
the model once with the reason.

```bash
fruxon llm-providers configs list anthropic -o json        # a published config's id
fruxon dashboards generate --ask "signed partners this month, and what is stuck" \
  --llm-config <config> --provider anthropic --model claude-sonnet-5-5 -o json > draft.json
fruxon dashboards evaluate --file draft.json --application <app>
fruxon dashboards generate --ask "add a goal of 8 a month" --current draft.json \
  --llm-config <config> --provider anthropic --model claude-sonnet-5-5 -o json > draft.json
fruxon dashboards create --file draft.json --application <app>
```

Without `--save` nothing is stored. Refused twice is
`400 dashboard_draft_refused`: ask more plainly, or use a stronger model.
When you are the one driving the CLI, you can usually write the body
yourself from the reference above; `generate` is for a person who wants
a first draft without writing JSON.

## Common pitfalls

- **A key in the wrong place is dropped, not refused, by the server.**
  `"groupby"`, `"type_key"`, or `"chart"` on a NUMBER would vanish
  silently; the CLI catches these locally and names the right key.
- **`dashboard_invalid` names the first problem only.** Fix it and
  preview again; there may be another.
- **`STALE` after a type change.** Renaming a field or removing an
  option a widget names makes it STALE everywhere. Evaluate the
  dashboards after changing a record type.
- **A GOAL's window is its period**, not the dashboard's range: a
  monthly goal counts this calendar month whatever `--range` says, and a
  `DAY` goal today from midnight in the evaluation's time zone.
- **Days run midnight to midnight in one time zone**: the person's own
  when the dashboard is evaluated for one (`--owner`, an owner link) and
  they told an agent theirs (`set_user_timezone`), else the workspace's
  (Settings → General → Calendar), else UTC. `evaluate -o json` names it
  in `timeZone`; left out, days are UTC. Before 03:00 in Israel with no
  workspace zone set, "today" still holds yesterday's evening: ask the
  user to set the workspace's zone rather than shifting a goal.
- **A RECORDS widget ignores the range unless it sets `dateField`.**
  "Top issues" without one ranks every ticket ever filed; with
  `"dateField": "createdAt"` it ranks the ones filed in the range.
- **WORK_COVERED reads zero** until a RECORD_EVENTS widget or row on the
  same dashboard sets `minutesSaved`.
- **A ledger `stage` must be one the automation declares.** A stage it no
  longer has makes the widget `STALE`; a stage on `ADMITTED` or a FUNNEL is
  refused.
- **Grouping by `ignoreReason` or `data.<key>` reads the items' content.**
  In a workspace that protects its data the widget is `FORBIDDEN` for
  everyone; group by `status` or `stage` there. An ITEM_LIST is
  `FORBIDDEN` there too: count the items instead.
- **A finish counts at the stage it finished from.** `FINISHED` with a
  Done stage (one items land at, such as `filed`) counts nothing: narrow to
  the process stage before it, or group by `stage` without a metric.
- **`splitBy` and `stage` don't mix.** A split shows every stage the
  items moved from; narrow to one stage without a split instead.
- **No markers is not no deploys.** `markDeploys` needs `revisions:read`;
  a reader without it gets the trend with no `markers` at all.
- **An `OWNER` dashboard can't read an Application type.** A count of
  every order is nobody's own; build that one as a second, `APPLICATION`
  dashboard.
- **AGENT_USAGE needs `executions:read`** and LEDGER sources need
  `triggers:read`; without them the widget is `FORBIDDEN`, not empty.

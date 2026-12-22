---
name: fruxon-use-integrations
displayName: Use Integrations in Fruxon
description: >
  Wire integration tools into an agent: discover what's connected,
  attach the right tool, point it at a credential slot. Load when
  adding tools (Slack, GitHub, Jira, Drive…) to a Fruxon agent.
---

You are now operating as a Fruxon integrations specialist.

## Discovery
- `fruxon describe` — whole CLI tree as JSON (recommended for an
  AI-agent driver — gives commands, flags, types, and examples in
  one call).
- `fruxon integrations list` — the integration **catalog** for your
  workspace (id, displayName, type, tags). Being listed means the
  integration exists, NOT that credentials are configured. Filters
  (from the server's `IntegrationListRequest`):
  `--has-configs` (only *connected* ones — the quick "what can I
  actually use" view), `--has-triggers` (integrations that declare a
  trigger), `--has-channels` (messaging-capable: Slack/Telegram/Twilio/…),
  plus `--query` / `--type` / `--tag` (repeatable).
- `fruxon integrations configs list <integration>` — the **tenant
  configs** configured for that integration: their ids, and whether
  each is published. This is how you get the `tenantConfigId` a slot
  needs. `fruxon integrations configs get <integration> <config>`
  prints one config's full payload (auth shape, `publishedRevisionId`)
  — use it to confirm a config is published before pointing a slot at it.
- `fruxon integrations configs update <integration> <config> --file <patch.json>`
  changes a config's **draft**: the file holds only the fields to change
  (e.g. `{"egressCountry": ""}` clears an egress pin). Tool calls keep
  resolving the **published** revision, so follow with
  `fruxon integrations configs publish <integration> <config> --yes`, which
  every agent using the config picks up on its next call — ask the human
  first. No credential yet? `fruxon integrations configs create
  <integration> --simulated --application <app>` publishes a config, in the
  agent's Application, whose sandbox runs are
  answered from a simulated store (seed it with `configs sandbox generate`),
  so the agent can be built and tested before the human connects. Don't collect secrets in chat to put in a patch: credentials are
  entered in the dashboard.
- `fruxon integrations configs targets <integration> <config>` shows which
  repositories or projects a config's credential is used on (GitHub, GitLab,
  Sentry, GCP). `--add owner/repo`, `--remove` and `--set` change the list
  on the draft; `--all` uses everything the credential reaches; `--available`
  lists what it reaches. Under a list the agent is told the targets and a
  call naming another one is refused, so add the repository before blaming
  the tool. The credential is never sent. Publish afterwards.
- `fruxon integrations configs retention <integration> <config>` shows how
  long each person's own credential under a config is kept; `--max-age 8h`
  (5 minutes to 30 days), `--end-with-conversation`, `--discard-refresh-token`
  (OAuth sign-in only; both need a period) or `--remove` set it on the draft
  without touching the saved credentials. Only for a config people connect
  their own account under (level `USER` / `USER_WITH_APPLICATION_FALLBACK`).
  Publish afterwards, as for `configs update`, and ask the human first: a
  shorter period also ends connections people already made.
- `fruxon integrations get <id>` — catalog metadata for one
  integration (description, tags). (It does not report auth status —
  use `configs list` for that.)
- `fruxon tools list <integration>` — tools the integration exposes
  (id, displayName, toolType, actionType — e.g. `READ_ONLY`).
- `fruxon tools get <integration> --tool <tool>` — the tool descriptor: id,
  type, actionType, **and its `parametersMetadata`** (each input's
  name/type/required/description). The LLM fills these at call time,
  so this is where you learn the shape the agent has to produce.

  The tenant list API deliberately omits internal platform tools, so
  `tools list knowledge_base` and `tools list assets` may be empty even
  when the tools are runnable. Their known IDs are
  `create_knowledge_document`, `get_knowledge_document`,
  `publish_knowledge_document`, `search_knowledge_base`, and
  `update_knowledge_document` under `knowledge_base`; and
  `list_asset_documents`, `read_document_chunks`, and `search_assets`
  under `assets`. Pass any one to `tools get ... --tool ... -o json` to
  discover its exact parameter metadata.

  Where the two families meet, mind which id you are holding. A
  `search_assets` hit carries **two**: `document_id` is the index's own
  id for the indexed copy — what `read_document_chunks` takes, alongside
  `asset_id` — while `knowledge_document_id` is the editable document,
  and the only one `get_knowledge_document` and
  `update_knowledge_document` accept. They are never interchangeable,
  and `document_id` is not stable: re-publishing a document whose body
  changed re-indexes it under a new one. `list_asset_documents` and
  `read_document_chunks` report `knowledge_document_id` too, and a hit
  from anything that is not a knowledge base simply has none.
- `fruxon agents schema <agent>` — the typed parameter metadata for
  the *agent that uses these tools*. Pair with
  `fruxon agents validate <agent> -p k=v` to pre-flight a `run`
  payload before submitting.
- `fruxon agents draft validate <agent>` — lint the draft body itself
  before pushing. It catches the integration-wiring mistakes that
  otherwise only fail at run time: a built-in tool placed in
  `definition.tools` instead of `provider.builtInTools`, an integration
  tool whose `integrationConfigId` isn't a declared slot, a tool that
  omits it where no binding can supply one, a slot id that isn't a
  GUID, and a binding key that disagrees with its slot.
- `fruxon assets create --file ./docs.pdf --application <app> -o id` +
  `fruxon assets wait <id>` — provision a file-backed RAG source, in the
  agent's Application, before adding it to the definition's
  `assetConfig.assetIds`. Use `fruxon assets list` / `get` for existing
  assets and `operations` to inspect ingestion progress.
- `fruxon assets create --file ./asset.json --application <app>` — an asset
  that reads through a connection (a repo, a folder): the body is a
  `CreateAssetRequest` (`fruxon assets create --schema`) with `config`,
  `integrationConfigId` (a connection of the same Application) and
  optionally `autoUpdate: {"strategy": "WEBHOOK"}`. A `.json` with no
  top-level `config` is refused, not uploaded: pass a JSON document to
  `--upload` instead.

## The two tool flavors
Confirm which kind a tool is before placing it in the definition:

**Integration tools** — tied to an external service. Found via
`fruxon tools list <integration>`. Examples: `slack.send_message`,
`github.list_commits`, `jira.create_issue`.

   Where they go: `definition.tools`.
   Required fields:
   - `toolKey.integrationId` = integration id (`"slack"`)
   - `toolKey.id`           = tool id (`"send_message"`)
   Optional:
   - `integrationConfigId`  = the **id of an integration slot** the
                               revision declares (see next section) —
                               a GUID, NOT the tenant config id. Omit
                               it to inherit the agent-wide binding for
                               the integration, which is the usual case;
                               pin it only to single out one slot among
                               several.

**Built-in tools** — provider-native or Fruxon-native. Examples:
`web_search`, `code_interpreter` (provider-specific),
`approval_request` (Fruxon, cross-provider).

   Where they go: `definition.provider.builtInTools`.
   Required fields:
   - `toolKey.integrationId` = `""`  (empty string, important!)
   - `toolKey.id`           = tool name (`"web_search"`)
   - NO `integrationConfigId`

## Declaring integration slots & bindings
A revision never embeds credentials. It declares **slots** that point
at a published tenant integration config, and tools reference a slot
by id. Three pieces, all at the top level of the revision body:

1. **`integrationSlots`** — one entry per credential used:
   ```jsonc
   {
     "id": "<GUID>",                  // YOU mint it; tools reference it
     "integrationId": "slack",        // must match the tenant config's integration
     "displayName": "Slack",
     "tenantConfigId": "<config-GUID>"  // a PUBLISHED tenant config
   }
   ```

   **Two connections of one integration.** Give each slot an `alias`
   (lowercase letters, digits, `-`, `_`; at most 32 characters; unique
   within the integration) and bind one of them in
   `integrationBindings` as the default:
   ```jsonc
   { "id": "<GUID-1>", "integrationId": "github", "displayName": "Acme", "tenantConfigId": "<config-1>", "alias": "acme" },
   { "id": "<GUID-2>", "integrationId": "github", "displayName": "Globex", "tenantConfigId": "<config-2>", "alias": "globex" }
   ```
   Every tool of that integration then takes a required `connection`
   argument and the model names the alias on each call; the system
   prompt lists the connections and what each is for. A tool that sets
   `integrationConfigId` is pinned to that slot and takes no
   `connection` argument. An alias on a single connection does nothing.
2. **Each integration tool** either sets `integrationConfigId` to a
   slot's `id` (reuse the exact GUID) or omits it and inherits the
   binding below. An integration with exactly one slot is auto-bound by
   the server on create, so that case needs neither.
3. **`integrationBindings`** — `{ "<integrationId>": "<slotId>" }`, the
   agent-wide default slot for that integration. The key must equal
   the slot's `integrationId`.

Where the ids come from:
- `tenantConfigId` ← `fruxon integrations configs list <integration>`;
  pick a **published** config (slots reject unpublished ones).
- The slot `id` is a GUID you generate and reuse across the slot,
  every tool's `integrationConfigId`, and the binding value.

At save the server validates each slot's tenant config **exists**,
**matches the slot's `integrationId`**, and **is published** — but it
does NOT check that a tool's `integrationConfigId` actually matches a
slot. A wrong/typo'd config id therefore deploys fine and only fails
at run time. See `fruxon-build-agent` for a complete example body.

Nor does it check that an **OAuth** config (Gmail, Sheets, Outlook…)
has an account linked. A published one with nobody signed in — or
whose grant was revoked or expired — fails the first tool call with
"OAuth credentials are not configured for this integration".
`fruxon agents draft validate <agent> --online` flags it as an error
(`oauth_account_not_linked` / `oauth_grant_ended`), `agents check`
warns under *Integration accounts*, and `integrations configs list`
marks the row unhealthy. Fix: `fruxon integrations connect
<integration> --config <id>` mints the sign-in link.

## Skills from an integration's catalog
An integration can keep **skill templates** — a procedure plus the tools of
that integration it needs ("issue a refund" under `stripe`). An agent never
reads the catalog at run time: you copy a template into the draft and the
revision owns the copy.

**Some integrations come with skills Fruxon wrote** (Gmail, Jira, Slack,
Rivhit, iCredit to start) — check for them before writing a procedure
yourself. They are listed first with `author: FRUXON` (`fruxon skills list
<integration> --author fruxon` shows only those) and are **read-only**:
`fruxon skills update` / `delete` on one is refused (400, exit 12). The
usual path is to copy one into the agent as below; if it needs to differ,
edit the copy in the draft, or write your own skill under a new id.

1. `fruxon skills list <integration>` — find one; `fruxon skills show
   <integration> <skill> -o json` gives the full record, its `author` and
   its `contentHash`.
2. `fruxon skills add <integration> <skill> --agent <agent>` copies it into
   the agent's server-side draft (not deployed): tools go on the slot the
   agent already uses for that integration, or inherit its binding, and
   `source` is recorded for you. `--pull` refreshes an existing copy to the
   template's current version. Pull the draft again afterwards if you edit
   it locally.

By hand (in a local draft file you are about to push), step 2 is: add it to
`definition.skills` with `id`, `displayName`, `description`, `instructions`
and `resources` as the template has them, each tool key as a
`{"toolKey": {...}}` entry (with `integrationConfigId` only to pin a slot),
and `"source": {"integrationId", "skillId", "contentHash"}` — never read at
run time; it is how a copy is known to be stale.

A copy is out of date when its `source.contentHash` no longer equals the
template's `contentHash` — `fruxon skills add … --pull` takes the change.
Editing or deleting a template changes no agent. For a Fruxon skill the
hash changes when Fruxon improves the guide, so a stale copy is how you
learn there is a better version.

## Common pitfalls
- Putting `web_search` in `definition.tools` instead of
  `provider.builtInTools` — resolution fails because there's no
  integration backing `("", "web_search")`.
- `integrationConfigId` not equal to a declared slot `id` — NOT caught
  at create; the tool call fails at **run** with an auth-not-found
  error. Keep the slot GUID identical in the slot, the tool, and the
  binding. (Leaving the field out is not this mistake — that inherits
  the binding. The one omission that breaks is an integration with
  several slots and no binding to choose between them.)
- Slot `id` (or `tenantConfigId`) not a GUID — rejected at create
  (`could not be converted to System.Guid`).
- Slot `integrationId` ≠ the tenant config's integration — rejected at
  create (a `slack` slot can't point at a `github` config).
- Mixing tool key forms — for Slack, `slack.send_message` is the
  PromptTemplate string form; `{integrationId:"slack", id:"send_message"}`
  is the object form. The CLI/JSON uses the object form.
- Using `IntegrationId: null` for built-ins — must be empty string
  `""`, not null.

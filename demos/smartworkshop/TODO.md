# TODO

Checkboxes track implementation or verification progress. `Status` records the current active-set, architecture, or verification state; tests were not run while preparing this list.

## ai

- [ ] `assistant` — Status: Not in `active.json`
- [ ] `contexts` — Status: Not in `active.json`

## analytics

- [ ] `analytics` — Status: Not in `active.json`
- [ ] `counters` — Status: Not in `active.json`
- [ ] `dashboard` — Status: Not in `active.json`
- [x] `logs` — Status: Active; integration and load checks are defined
- [ ] `streams` — Status: Not in `active.json`
- [ ] `telemetry` — Status: Not in `active.json`
- [ ] `usage` — Status: Not in `active.json`

## automation

- [ ] `sheduller` — Status: Not in `active.json`
- [ ] `webhooks` — Status: Not in `active.json`

## business

- [ ] `billing` — Status: Migrate from the current row/KV repository to SQL/Table format per specification
- [x] `clients` — Status: Active; integration and load checks are defined
- [ ] `equipment` — Status: Not in `active.json`
- [ ] `events` — Status: Not in `active.json`
- [ ] `finance` — Status: Not in `active.json`
- [ ] `invoices` — Status: Not in `active.json`
- [ ] `metering` — Status: Not in `active.json`
- [ ] `orders` — Status: Not in `active.json`
- [ ] `requests` — Status: Not in `active.json`
- [ ] `reviews` — Status: Not in `active.json`
- [ ] `staff` — Status: Not in `active.json`

## communications

- [ ] `calls` — Status: Active; verification not confirmed
- [ ] `chats` — Status: Active; verification not confirmed
- [ ] `community` — Status: Not in `active.json`
- [ ] `notify` — Status: Not in `active.json`
- [ ] `resonus` — Status: Not in `active.json`
- [ ] `support` — Status: Not in `active.json`
- [ ] `threads` — Status: Not in `active.json`

## content

- [ ] `classifier` — Status: Not in `active.json`
- [ ] `galery` — Status: Not in `active.json`
- [ ] `markdown` — Status: Reassess as a thin file-name-to-block-reference layer, not a standalone KV migration
- [ ] `scripts` — Status: Not in `active.json`
- [ ] `static` — Status: Not in `active.json`
- [ ] `struct` — Status: Not in `active.json`

## Infrastructure (Detonation / Expansion)

- Infrastructure services in this section belong in Detonation / Expansion, not in demo projects.
- [ ] `dag` — Status: Workflow trigger state used by the runtime; implement at the infrastructure level
- [ ] `dumps` — Status: Infrastructure concern; do not migrate as a standalone KV service
- [ ] `environment` — Status: Converged / auth-related workspace state; implement at the infrastructure level
- [ ] `files` — Status: Infrastructure concern; do not migrate as a standalone KV service
- [ ] `store` — Status: Infrastructure concern; do not migrate as a standalone KV service
- [ ] `oauth` — Status: Likely an infrastructure auth gateway; align with Detonation / Expansion protocols

## sequrity

- [ ] `access` — Status: Not in `active.json`
- [ ] `auth` — Status: Not in `active.json`
- [ ] `identity` — Status: Not in `active.json`

## Database Type Summary

Counts describe the current storage implementation in the service modules.

| Database type | Services in this TODO | Active services |
| --- | ---: | ---: |
| Column | 1 | 1 |
| SQL | 3 | 3 |
| KV | 40 | 0 |
| **Total** | **44** | **4** |

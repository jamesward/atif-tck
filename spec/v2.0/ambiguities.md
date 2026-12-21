# ATIF v2.0: open questions

Places where `SPEC.md` (v2.0, final, `spec/v2.0/SPEC.snapshot.md`) and its normative schemas leave
room for two readings that change a verdict. As for v1 (`spec/v1.8/ambiguities.md`), an adapter
declares its answer to each question in `capabilities.interpretations`; a case whose expectation
depends on a question lists it in `assumes`, and runs only where the adapter shares the answer.
The oracle can be run under any combination (`--interp AMB-1xx=value`), and `atif-check-cases`
checks every v2 case under all of them.

The numbering starts at AMB-101 so it never collides with the v1 questions. The first value listed
is the oracle's default.

| ID | Question | Answers | Python SDK (`atif` 2.0.0) |
| :--- | :--- | :--- | :--- |
| AMB-101 | Is an explicit `null` on a typed optional field a violation? The schema types have no `null`; Notation says omitted and `null` are "treated equivalently" where *behavioral* rules check presence. | `reject` (schema-violation), `absent` (same as omitted) | reject |
| AMB-102 | Is `1.0` an integer? JSON Schema 2020-12 says yes; many JSON libraries read it as a float. | `accept`, `reject` | accept |
| AMB-103 | Is a decimal string (`"1200"`) acceptable for an integer field? Readers SHOULD accept protojson's quoted int64s (Universal Reader Requirements 5), but writers MUST emit numbers and the schema says `integer`. | `reject`, `accept` | reject |
| AMB-104 | Must a media part's `source.media_type` fit its `type` (`image/*` for `image`, and so on, anything else for `document`)? SPEC.md states the prefix only as how `type` is inferred in events documents. | `reject`, `ignore` | reject |
| AMB-105 | With `schema_version` `ATIF-v2.<n>`, `n > 0`, are names the validator does not know (fields, record types, enum values, payload keys) errors? Readers SHOULD accept any v2.x minor (Reader Requirements 4). | `lenient`, `strict` | lenient |
| AMB-106 | Is a repeated `event_id` an error? The field table says it is unique; Phase 1 deduplicates repeats. | `warn`, `reject` | warn |
| AMB-107 | In events documents, does an action marker in `Step.content` resolve in its own logical step (as it must after consolidation) or anywhere in the trajectory? | `step`, `trajectory` | step |
| AMB-108 | May one `environments[]` array repeat a `name`? `name` is the key `Action.environment_name` refers to. | `reject`, `accept` | reject |
| AMB-109 | What is a valid extension namespace? "reverse-DNS domain or RFC 3986 URI". Modelled: two or more dot-separated labels of letters, digits, `-` and `_` starting with a letter, or a URI scheme, `:` and at least one URI character. | `rdns-or-uri` (only answer modelled) | rdns-or-uri |
| AMB-110 | Is a step record whose trajectory has no `trajectory` record in the file a violation? Record Ordering 4 says the trajectory record precedes its steps. | `reject` (step-before-trajectory), `accept` | reject |

## Not modelled

The oracle takes one reading of these. No case depends on them.

- **AMB-111: derived lineage fields.** Are `ancestor_trajectory_ids`, `trajectory_depth`,
  `child_trajectory_ids` and `parent_step_id` checked against the file's lineage? They are
  defined as derived, and partial exports MAY point outside the file. The oracle checks only
  roots (depth 0, no ancestors) and `step_count`, as the upstream registry does.
- **AMB-112: derived step fields in events documents.** SPEC.md's Step table marks `step_id`,
  `event_ids` and `original_trajectory_*` "Omitted" in events documents, but the `StepEvent`
  schema allows them. The oracle follows the schema.
- **AMB-113: `Action.environment_name`.** Does it have to name a declared environment? The oracle
  does not check it.
- **AMB-114: open vocabularies.** "Accepts custom lowercase strings": is an upper-case custom
  value a violation? The oracle does not check case.
- **AMB-115: huge numbers.** `1e400` is valid RFC 8259 JSON. The oracle reads it exactly, so it is an
  integer out of every wire range, and a valid `number`.

## Decided by the TCK

Places the text could be read two ways, where the TCK takes one reading because only one fits the
rest of the spec. Cases depend on these, so each is stated here and in the cases' adjudications.

- **An absent `first_step_id` in Delta Mode.** Record Ordering 6 says steps start "at
  `first_step_id`", and the field table says `first_step_id` is derived, "`1` by default; `K` or
  `K+1` in Delta Mode". Read literally, a Delta child without the field must start at step 1. But
  a Delta child exists to omit its parent's prefix, and derived fields are what hydration fills
  in, so pre-hydration documents lack them (upstream's `conformance/v2/hydration` inputs do). The
  TCK reads an absent `first_step_id` as: a Delta child starts at its first step, any other
  trajectory at 1. The parent chain must still supply the omitted prefix (for a step-free child,
  `1 .. first_step_id - 1`, or else `1 .. parent_step_id`, as in Step ID invariance). Upstream's
  validator reads it the same way.

# Shopping needs from a saved meal plan (W17)

Shopping needs are a deterministic read of saved assignments, current recipe
composition and optional current Pantry stock. The backend already provides the
W17 API; this slice verifies its integration with W16 replacements and records
the contract for the W18 Flutter screen. It adds no persistent shopping-list
table, migration, provider call or new API version.

## Selecting the source and the owner

Use `GET /api/v1/meal-plans/{meal_plan_id}/shopping-list` for one selected saved
plan. The application chooses the plan explicitly; the backend has no implicit
"active plan" flag. A missing or foreign plan returns 404; authentication is
required. Reads never change the plan, recipes or Pantry.

`GET /api/v1/shopping-list` combines **all** of the authenticated user's plans in
a required `from_date` / `to_date` range. Distinct plans are separate demand,
including alternative plans for the same date. Do not use this combined endpoint
as a substitute for a screen that promises the needs of one selected plan.

Both endpoints accept inclusive date filters, `meal_type` and
`subtract_pantry=false` by default. Dates are optional for the selected-plan
endpoint. Invalid ranges and blank meal types return 422. Meal type filtering
uses the saved assignment's label, case-insensitively, including legacy labels.

## Ingredient identity, quantities and ordering

- `ingredient_id` is the canonical ingredient UUID. Multiple recipes referring
  to the same UUID produce one row; names are display labels. Renames preserve
  references. Normalized duplicate names are already rejected by the ingredient
  catalog. Synonym/translation merging remains outside this API; similar names
  must not silently combine distinct foods. See [ingredient identity](ingredient-identity.md).
- All supported quantities are grams. Each recipe contributes its ingredient
  grams times `planned_servings / recipe.servings`; a null count contributes
  the whole recipe. Sum exact amounts by UUID before rounding once to hundredths
  with `ROUND_HALF_UP`. See [portions](meal-plan-slots.md#planned-portions-w122).
- The response contains `ingredient_id`, `ingredient_name`, nullable
  `ingredient_category`, and decimal `required_quantity_g`. With subtraction off,
  `pantry_quantity_g` and `missing_quantity_g` are null. With subtraction on,
  use only this user's stock (zero if absent); missing is `max(required - stock, 0)`.
- Rows sort by ingredient name, then UUID. A quantity rounded to zero or a fully
  stocked ingredient can still have a row; clients can choose to show or hide it
  without interpreting zero as missing data. No assignments returns `[]`.

## Regeneration and W18 refresh rules

There is no stored generated copy to synchronize. Each GET recomputes from
committed state. Adding, editing or deleting assignments, confirming a W16
replacement, editing recipe quantities/yield, or changing Pantry stock affects
the next read. Deleting a plan leaves no cached combined demand for it.

Opening a replacement preview has no effect. Confirmation updates only the
chosen assignment; the next list read removes its old ingredient contributions
and adds its confirmed recipe/portion. Replaying the same confirmation leaves
the same needs. A rejected or rolled-back confirmation preserves the previous
needs and stock. The Flutter screen should refresh after a successful plan
change, when reopened, and on explicit retry/refresh; it should discard account
scoped results when the session changes. An open screen does not receive pushes.

The existing `POST /api/v1/shopping-list/add-missing-to-pantry` is a separate
explicit Pantry mutation, not a checkbox or implicit consequence of reading the
list. Its combined-plan scope and transaction rules remain unchanged. See
[Pantry refill concurrency](pantry-refill-concurrency.md).

## Behavior examples and verification

- Two recipes containing the same ingredient UUID aggregate into one row.
  Three one-portion uses of a three-serving recipe with 0.01 g sum to 0.01 g;
  rounding each assignment first would lose the demand.
- A selected plan needs 33.34 g of a shared ingredient, with 12 g in Pantry:
  missing is 21.34 g. A confirmed replacement changes demand to 13.34 g and
  missing to 1.34 g. The old-only ingredient disappears, the new-only ingredient
  appears, another date is unchanged, and replay does not add demand or stock.
- A failed confirmation preserves both lists and Pantry. A foreign plan is 404;
  a foreign user's plans and stock cannot affect the caller's combined result.

Existing shopping, portions, identity and Pantry concurrency suites cover the
base contract. `test_shopping_list_regeneration_api.py` adds the replacement,
rounding/filter, replay, failed-write recovery and plan-deletion integration.
These tests run on a disposable local database or CI, never staging.

## Flutter screen (W18)

Home's Shopping List entry opens a saved-plan picker. The same list can be opened
from a saved plan's basket action. The `/meal-plan/saved/:planId/shopping-list`
route loads the selected plan and its shopping rows with `subtract_pantry=true`;
it never requests the combined demand of alternative plans. The screen groups
rows by their existing category, with a localized fallback for missing categories,
and displays needed grams, current Pantry grams and missing grams. Ingredient and
category names remain catalog data; numeric formatting and UI labels use the app
locale. Empty plans, unavailable plans, loading, network errors and retry have
explicit states. Long lists build rows lazily and names wrap.

The calendar action opens the same saved plan. A confirmed W16 replacement
invalidates that plan's shopping read for the captured login lifetime. Opening
the basket again fetches updated rows even when another shopping screen for the
same plan remains in the navigation stack. Returning from the plan also refreshes
the read. Closing a preview preserves the current shopping quantities.
Refresh and pull-to-refresh also reload. Old rows are hidden while a refresh
is pending or has failed. The read is keyed by the selected plan and login
lifetime, cancelled on disposal,
and checked for session ownership before and after transport. Logout prevents
late results from appearing in a new login. No shopping data is written to disk.

This slice is a read-only shopping view. Purchase checkboxes, persistent checked
state, ingredient synonym merging, a Pantry refill button and redesign remain
separate work. In particular, reading or marking a local UI control must never
be treated as a purchase that modifies stored Pantry quantities.

Repository and widget tests exercise malformed responses, owner session changes,
cancelled requests, selected-plan navigation, empty/error/retry states, 120 long
ingredient names at 360 × 640 with larger text, and list refresh after a confirmed
replacement through both Back and the basket, plus closing an unconfirmed
preview. The Maestro save/reopen flow checks 100 g before replacement and 90 g
when opening another shopping screen through the basket and returning to the
existing shopping screen afterwards. YAML validation alone
does not establish that this flow has run on Android.

## Cook from Pantry (W20)

The Pantry screen opens the authenticated
`GET /api/v2/recipes/suggestions/from-pantry` read. It ranks the user's saved
recipes using canonical ingredient IDs and returns the missing grams for all
servings of each recipe. A recipe for two servings that needs 400 g of cooked
buckwheat with 350 g in usable stock shows a deficit of 50 g.

The server uses the same nutrition, diet and ingredient checks as planned meal
replacement. A recipe needs complete nutrition data. A configured cooking time
limit requires a known preparation time within the limit. For each recorded
allergy, every ingredient needs reviewed evidence of absence.

Pantry stores expiry as a UTC date in the app. Stock is usable through its
recorded date and counts as unavailable on later dates. Recipes with better
stock coverage rank first. When coverage and shortages are equal, the closest
expiry comes first, then the best fit between one serving and the profile's
per-meal nutrition targets. The suggestion screen offers refresh and opens the
existing saved recipe detail.

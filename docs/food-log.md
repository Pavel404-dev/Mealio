# Food diary

The diary records actual consumption from saved recipes, individual catalog
products and meals composed of several catalog products. Recipes use servings.
Individual products and the components of a meal use grams. These records do not
consume pantry stock or alter plans.

## Date, portion and source

- Flutter sends the UTC instants for the selected local midnight and the next
  local midnight to `GET /api/v1/food-log/v3?start=…&end=…`. The start is included
  and the end is excluded. A daylight saving transition can make the interval
  shorter or longer than 24 hours. The server accepts positive intervals up
  to 26 hours. Changing the device time zone can move a recorded instant to
  another calendar day.
- `POST /api/v1/food-log` accepts a saved recipe ID, a request UUID reused for
  retries, an offset-aware consumption timestamp and 0.01 to 12 servings at
  hundredth precision. The entry stores the recipe title, whole-recipe
  nutrition and serving count at the time of recording. If any ingredient
  lacks nutrition data, the request fails with `incomplete_recipe_nutrition`.
  The [starter toast flow](starter-toast.md) also sends the optional
  `expected_recipe_updated_at` timestamp. A new attempt based on an outdated
  recipe returns HTTP 409 with `recipe_changed`. An accepted request is replayed
  before checking this precondition. Omitting it preserves older request hashes.
- `POST /api/v1/food-log/ingredients` accepts `ingredient_id`, `request_id`,
  `consumed_at` and `quantity_g` (0.01 to 99999999.99 g, exactly representable
  at hundredth precision). It snapshots the catalog name, original nutrients
  and their `portion_g` together under the existing nutrition writer gate.
  The catalog is shared, but the resulting diary entry belongs only to the
  signed-in user. Missing nutrition fails with `incomplete_ingredient_nutrition`;
  declared exact zeros are valid. The rounded `per_100g` read projection is
  never used as a calculation or storage basis.
- `PATCH /api/v1/food-log/v2/{id}` accepts a new consumption time, a new portion
  or both. Use `servings` for a recipe and `quantity_g` for a product. It locks
  the owner's entry and rescales its saved values. Supplying the wrong amount
  unit returns HTTP 422. Source, title, nutrient values and scaling basis are
  fixed. Recipe and catalog edits preserve diary history. Source deletion
  clears the link and preserves the snapshot.
- `POST /api/v1/food-log/meals` accepts `request_id`, `title`, `consumed_at`
  and `ingredients`. The trimmed title must have 1–255 characters. Each of the
  2–20 distinct catalog products supplies `ingredient_id` and `quantity_g`
  with the same precision and range as an individual product. The meal stores
  each product's name, original nutrients and portion basis alongside its
  recorded grams. A product without complete nutrition prevents the entire save.
- `PATCH /api/v1/food-log/meals/{id}` accepts a new title, time or full
  `ingredients` array. Existing components keep their snapshots, even after
  catalog deletion. New components take a snapshot at the time of the edit.
  The day total uses the sum of all scaled components.
- `DELETE /api/v1/food-log/v2/{id}` removes any owned diary entry and its
  component rows when present.
- All queries and changes are scoped to the signed-in user. While an entry
  exists, retrying its original request UUID and inputs returns that entry.
  Using the same UUID with different inputs returns HTTP 409.

The new Flutter app reads the complete diary through `/food-log/v3`. A meal
response has `source = meal`, its title, consumption time, scaled nutrition and
the ordered `ingredients` list. Each component returns its historical catalog ID,
recorded title and quantity in grams. Recipe responses retain `source = recipe`,
`recipe_id` and `servings`. Product responses retain `source = ingredient`,
`ingredient_id` and `quantity_g`.

Older clients continue to get recipe-only totals from `GET /food-log` and
recipe-plus-product totals from `GET /food-log/v2`. The corresponding PATCH
routes accept only the sources included in those views. The original delete
route remains available with its 204 response. Deploy the upgraded backend and
migration before distributing the new APK. After an uncertain save the editor
preserves the same request UUID and inputs. It prevents old-session writes and
late responses from crossing a login change.

Daily totals sum the exact scaled contributions before rounding once to
hundredths. Three entries worth one-third of a kcal display 0.33 kcal each
and total 1.00 kcal.

## Ate as planned (W22)

In a saved plan, tap **Ate as planned** on a meal for today or an earlier
local date. The app uses that calendar date and the current local clock time.
It displays actual diary totals separately from the planned amounts. Merely
saving a plan contributes nothing to the diary.

`POST /api/v2/meal-plans/{meal_plan_id}/items/{item_id}/eaten` accepts the
displayed assignment and the same local day boundaries as the diary. This
example shows lunch in Prague on the day the clocks go back.

```json
{
  "recipe_id": "ee961d2e-2de2-4421-91d3-7d7374e6f953",
  "planned_date": "2026-10-25",
  "meal_type": "lunch",
  "planned_servings": "1.25",
  "consumed_at": "2026-10-25T12:30:00+01:00",
  "day": {
    "start": "2026-10-25T00:00:00+02:00",
    "end": "2026-10-26T00:00:00+01:00"
  }
}
```

- The server locks the owner's saved assignment under the nutrition writer
  lock. It checks the recipe, date, label and portion against the displayed
  values. A stale card returns 409. Missing or foreign items return 404.
  The day must span 22–26 hours with boundaries consistent with the planned
  date and contain the supplied timestamp. Invalid input or incomplete recipe
  nutrition returns 422 without a partial save.
- The server snapshots the saved recipe and uses the stored
  [planned portions](meal-plan-slots.md#planned-portions-w122). Explicit
  `planned_servings: null` means the whole recipe. The plan stays unchanged.
- HTTP 200 returns `item_id`, the recipe diary `entry` and `daily_nutrition`
  for the supplied day. The transaction computes the actual totals with the
  v3 diary calculation, including manual entries, products and composed meals.
  Flutter displays these totals immediately and invalidates the cached day.
- The item ID is the idempotency key. While the entry exists, concurrent taps
  and retries with different times return it without overwriting the first
  timestamp or subsequent diary edits. Totals reflect the current diary, so
  they can change between retries. A different item using the same recipe
  has its own entry. Deleting a diary entry allows a fresh mark.
- `GET /api/v2/meal-plans/{meal_plan_id}?include_nutrition=true&include_food_log=true`
  returns `food_log_entry_id` on each item, null when unmarked. Without
  `include_food_log`, the existing response is unchanged. Reopening a marked
  day loads the actual totals from the diary. Moving a diary entry to another
  day keeps the link and moves its contribution with it.
- A linked item cannot be replaced, even when its local diary date is still
  in the future in UTC. Both a new replacement preview and confirmation of
  an older proposal return 409. Flutter offers **Refresh plan** to show the
  current assignment and actual totals. Confirmation checks the link under
  the same writer lock as the mark. If replacement wins first, a mark with
  the old assignment returns 409. Replaying an already applied replacement
  returns its receipt without changing the meal. Deleting the linked entry
  restores the normal date and slot eligibility rules.
- Manual item edits in v1 and v2 lock the same assignment as the mark.
  Changing a linked recipe, date, meal type or planned portion returns 409.
  Saving the same values still succeeds. Delete the diary entry first to
  change the assignment. If the edit wins a race, the stale mark returns 409.

## QA example

Log one portion of the two-serving chicken, buckwheat and broccoli recipe
with 933 kcal for the whole recipe. Check that the selected day gains
466.50 kcal. Editing the entry to 0.5 servings should reduce the contribution
to 233.25 kcal. After deleting the entry, reopen the diary and check the
original daily total.

For a product with 148 kcal, 5.2 g protein, 24 g carbs and 2.8 g fat per 40 g,
record 75 g. The contribution must be 277.50 kcal / 9.75 / 45.00 / 5.25 g.
Edit it to 25 g: 92.50 kcal / 3.25 / 15.00 / 1.75 g. A recipe already in the
day must remain unchanged; deleting the product restores the earlier totals.
Changing or deleting the catalog product must preserve the recorded name and
nutrition, including when editing grams afterward. Another account cannot see,
edit or delete the entry, even though it can log the same shared catalog product
in its own diary. A retry after a lost save response must not add another entry.

For a composed meal, use rice with 130 kcal per 100 g and chicken with 165 kcal
per 100 g. Record 75 g rice and 100 g chicken under one title. The day gains
262.50 kcal. Tap the meal entry and edit the rice to 25 g. The contribution
drops to 197.50 kcal. Close and relaunch the app, reopen the same day and check
the two amounts and the day total. Deleting the meal restores the prior totals.
After changing or deleting a product in the catalog, editing its recorded grams
still uses the saved nutrition.

## Migration and rollback

Revision `92c4e61b8a07` extends `71e2a983d4c6`. Existing entries become
`source = recipe` without rewriting their snapshots or request hashes. New
constraints enforce the source-specific amount and snapshot basis even when
the catalog/recipe link has been cleared.

Downgrade takes a table lock and refuses to run while any product entries
exist, including entries whose catalog product was deleted. It never deletes
history or converts grams into servings. After product logging, keep a backend
that understands both sources and the upgraded schema. Rolling the backend
straight back to PR #260 is unsafe: its unfiltered diary reader cannot scale
product rows with null servings. Prefer a compatible forward fix; an older
backend or schema requires a separate owner-approved plan for product history
and client compatibility. With recipe entries only, downgrade and re-upgrade
preserve all original values.

Revision `a6c5e0b12d49` extends `92c4e61b8a07` with the meal source and a child
table for the component snapshots. The downgrade locks the entry table and
refuses to proceed while any meal entries exist. Once a meal is recorded, keep
a meal-aware backend. The backend from PR #261 assumes every non-product row
has recipe servings when reading `/food-log/v2`, so a compatible forward fix
is the recovery path while meals exist.

Revision `f51adc827b39` extends `a6c5e0b12d49`. A nullable foreign key and
partial unique index allow one linked recipe entry per plan item. Existing
entries stay unlinked. Deleting a plan or item clears the link and preserves
the diary snapshot. Downgrade refuses to discard active links because that
would remove the duplicate protection. Deploy the migration and backend
before the Flutter update.

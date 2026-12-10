# Food diary

The diary records actual consumption from saved recipes and individual catalog
products, with its own entries and daily totals. Catalog products use grams;
recipes use servings. These records do not consume pantry stock or alter plans.

## Date, portion and source

- Flutter sends the UTC instants for the selected local midnight and the next
  local midnight to `GET /api/v1/food-log/v2?start=…&end=…`. The start is included
  and the end is excluded. A daylight saving transition can make the interval
  shorter or longer than 24 hours. The server accepts positive intervals up
  to 26 hours. Changing the device time zone can move a recorded instant to
  another calendar day.
- `POST /api/v1/food-log` accepts a saved recipe ID, a request UUID reused for
  retries, an offset-aware consumption timestamp and 0.01 to 12 servings at
  hundredth precision. The entry stores the recipe title, whole-recipe
  nutrition and serving count at the time of recording. If any ingredient
  lacks nutrition data, the request fails with `incomplete_recipe_nutrition`.
- `POST /api/v1/food-log/ingredients` accepts `ingredient_id`, `request_id`,
  `consumed_at` and `quantity_g` (0.01 to 99999999.99 g, exactly representable
  at hundredth precision). It snapshots the catalog name, original nutrients
  and their `portion_g` together under the existing nutrition writer gate.
  The catalog is shared, but the resulting diary entry belongs only to the
  signed-in user. Missing nutrition fails with `incomplete_ingredient_nutrition`;
  declared exact zeros are valid. The rounded `per_100g` read projection is
  never used as a calculation or storage basis.
- `PATCH /api/v1/food-log/v2/{id}` accepts a new consumption time, a new portion
  or both: `servings` for a recipe, `quantity_g` for a product. It locks the
  owner's entry and rescales its saved values. Supplying the wrong amount unit
  returns HTTP 422. Source, title, nutrient values and scaling basis cannot be
  replaced. Recipe/catalog edits and deletion preserve diary history; deletion
  only clears the source link. `DELETE /api/v1/food-log/v2/{id}` removes the
  diary entry.
- All queries and changes are scoped to the signed-in user. While an entry
  exists, retrying its original request UUID and inputs returns that entry.
  Using the same UUID with different inputs returns HTTP 409.

The explicit `/food-log/v2` read/update contract supports both sources. Recipe
responses retain `source: recipe`, `recipe_id` and `servings`. Product responses
use `source: ingredient`, `ingredient_id` and `quantity_g`. Both include title,
consumption time and scaled nutrition; the v2 day combines both sources.

The original `GET /food-log` remains a recipe-only view with recipe-only totals,
and the original `PATCH /food-log/{id}` only accepts recipe entries (a product
ID returns 404). Their response schemas remain unchanged for the APK from
PR #260. The original delete route remains available with its 204 response.
The new Flutter app reads and edits through v2, so it shows the complete diary.
Deploy the upgraded backend and migration before distributing the new APK;
older clients continue to show their recipe view until updated.
The editor preserves the same request UUID and inputs after an uncertain save,
and prevents old-session writes or late responses from crossing a login change.

Daily totals sum the exact scaled contributions before rounding once to
hundredths. Three entries worth one-third of a kcal display 0.33 kcal each
and total 1.00 kcal.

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

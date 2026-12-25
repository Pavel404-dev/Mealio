# Starter toast and catalogue search

This pilot connects the existing offline avocado and egg toast to [saved
recipes](frontend-recipes.md) and the [diary](food-log.md). It uses the curated
steps in the four app languages. It makes no model calls and requires no new
provider key. The [first plan](starter-catalog.md#saving-the-first-three-dishes)
also supports measured lunch and dinner recipes. Only the toast cooking
flow has a direct diary action.

## Cooking and saving

- A verified user can open the weight sheet from the overview or after cooking.
  One serving is two slices. The default is two eggs. Milo suggests dividing one
  egg between the two slices. The counts, weights and instructions follow that
  choice. A confirmed edit is usable for cooking even when the network is down.
- The heart keeps a local favorite. Explicit **Save to my recipes** creates a
  normal personal recipe. Reopening the same measured variant can find it again.
  Changing language preserves the original saved title and steps. Editing a
  personal copy through the recipe API detaches it from the template.
- On completion, users can leave, save the recipe or record what they ate.
  The selector starts at one serving and moves in half servings up to the
  prepared amount. A "half" always means one toast, regardless of batch size.
  Only explicit diary submission records consumption. Inventory and the meal
  plan are unchanged.

## Measurements and evidence

Revision `9fc01d08bb18` pins three UUID pairs and source references in
[the frozen snapshot](../backend/app/db/ddl/starter_toast_v1.py).
Values are per 100 g of edible input, before cooking.

| USDA SR28 NDB No. | Food | Default per item | kcal | Protein g | Carbs g | Fat g |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 18075 | Commercially prepared whole-wheat bread | 32 g per slice | 252 | 12.45 | 42.71 | 3.50 |
| 09037 | Raw avocado flesh | 80 g per serving | 160 | 2.00 | 8.53 | 14.66 |
| 01123 | Whole raw egg without shell | 50 g per large egg | 143 | 12.56 | 0.72 | 9.51 |

The bread and egg defaults use the corresponding SR28 household measures.
The avocado amount comes from the existing starter recipe. Brands, slice
sizes and egg sizes vary. The values are estimates. These rows add no allergen
verification or individual dietary guarantees.

The underlying edition is USDA National Nutrient Database for Standard
Reference, Release 28. Reproduce the lookup from the
[archived ASCII release](https://github.com/GraemeHerrington/USDA-SR28-PostgreSQL/blob/e5f695a6740d4253bd943772171f9bd81473dc66/sr28asc.zip)
or the [second copy](https://github.com/maxsu/USDA-SR28/tree/e9cf1bca802131e6a16f0e3cd35b6361b9026b69).
Match the five-character IDs in `FOOD_DES`, `NUT_DATA` (208, 203, 205, 204)
and `WEIGHT`. The archive SHA-256 is
`8308fd1d224ef1e5331093748007180da01a7ac713cbac6a1f5bc2a03e1ee70a`.
The app and migration work without these downloads.

## API and replay behavior

Both toast routes require the existing product access checks. The request to
`POST /api/v2/recipes/starter/toast/preview` contains five required integers.

```json
{
  "servings": 2,
  "eggs_per_serving": 1,
  "slice_g": 32,
  "egg_g": 50,
  "avocado_g": 80
}
```

The bounds are 1–6 servings, 1–2 eggs per serving, 1–250 g per slice,
1–150 g per shelled egg and 1–500 g of avocado per serving. Units stay the
same for a larger batch. The server chooses all three catalogue IDs and
calculates the nutrients. Missing or changed source data returns HTTP 409
with `starter_catalog_unavailable`. There is no partial calculation.

The preview is read-only. It returns gram weights per serving, the owner's
saved ID and timestamp if available, and two arrays indexed by half servings.
The first value is 0.5 serving, the second is 1 and the last is the full batch.

- `nutrition_by_half_serving` uses each ingredient's exact portion before
  rounding. An unsaved meal goes to `POST /api/v1/food-log/meals` with
  the chosen amounts in grams, including half grams.
- `recipe_nutrition_by_half_serving` scales the stored two-decimal batch
  as a recipe diary entry does. A saved recipe goes to
  `POST /api/v1/food-log` with `recipe_id`, `servings` and
  `expected_recipe_updated_at`. An edit between preview and a new submission
  returns `409 recipe_changed`. Recheck before logging. A retry of an already
  committed request can still recover its receipt.

`POST /api/v2/recipes/starter/toast/save` adds a nonblank `title` and three
nonblank `steps` from the localized client. These are private recipe text.
The response is HTTP 200 with a normal `RecipeRead`. A partial unique index
and the existing nutrition write lock protect the tuple of owner, version,
servings, egg count and three weights. A concurrent save or retry of the same
variant returns the existing copy. Neither endpoint accepts user-supplied
nutrients, ownership or product IDs.

A diary attempt freezes the UUID, timestamp, amount, title and source until
the server confirms it or rejects the first request unambiguously. During
the same cooking visit a retry reuses that request, even after a language
change. The app does not persist an offline write queue. After leaving an
unconfirmed visit or restarting, check the diary before submitting again.

## Finding a food

**More** filters all 13 starter recipes on device, including ingredient names
in English, Russian, Ukrainian and Slovak. Opening **Search products**
explicitly passes the search to the diary picker. The pantry and diary use
`GET /api/v1/ingredients` for blank browsing and authenticated
`POST /api/v1/ingredients/search` for typed input. The JSON body contains
`search` (1–255 characters after trimming), `limit` (1–100, default 50) and
`offset` (default 0). The response is a list of the existing `IngredientRead`
objects. Requests carry no typed text in the URL. Older GET clients keep
their existing behavior.

Search includes ordinary catalogue matches and curated aliases for the
[13 starter foods](starter-catalog.md). Exact names come before aliases when
the two overlap. Pagination follows ranking. UUIDs stay distinct even for
equal translated labels. The picker
retains loaded rows on a page failure and deduplicates UUIDs when pages overlap.
Load more uses the count of server rows, excluding local suggestions. Exact
ingredient matching and AI validation keep the [identity rules](ingredient-identity.md).

The new endpoint counts successful first pages and empty first pages in memory.
Every 50 such requests a worker emits one aggregate line to the Uvicorn logger,
then resets both counts. Incomplete windows disappear on restart. A search
request can reflect a pause in typing. The figures measure requests, not unique
people. The counters have no identifiers, individual timestamps or query text.
Blank browsing, rejected requests and continuation pages are excluded.

## Rollout and QA

Upgrade the backend schema and deploy the API before distributing a client
that uses these endpoints. Review possible UUID and normalized name collisions
before rollout. The migration fails atomically on collision. It never adopts
a public record by name. Public edits and deletion of managed foods return
`409 managed_ingredient`. The toast downgrade refuses referenced or changed
foods, allergen evidence and active template links. Keep the data and plan a
forward fix in those cases. Do not remove personal history to enable a rollback.

For a local check, follow the repository's authorized disposable database
workflow. Run `tests/test_starter_toast.py` and the Flutter tests under
`test/features/starter` and `test/features/food_log`. On a fresh verified
test account, try the following.

1. Select two servings and one egg per serving. Keep the default weights.
   Expect 128 g bread, 160 g avocado and 100 g egg. The batch is 721.56 kcal.
2. Save twice, including after a lost response. Verify one personal recipe,
   an empty diary and no inventory changes. A different account sees no copy.
3. Finish the three steps and log 0.5 serving. Expect one entry at 180.39 kcal,
   including after replay. Today reflects the same energy.
4. Repeat on an empty account without saving. Expect a single meal containing
   32 g bread, 40 g avocado and 25 g egg. Protein can differ by 0.01 g between
   the two methods (7.92 g from foods, 7.93 g from the stored recipe).
5. Check skip, offline cooking, 2× text, all four locales and the search
   examples `яйца`, `хліб`, `avokádo` and `whole wheat bread`.

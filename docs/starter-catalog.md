# Starter catalogue for the first day

Revision `11efc3fcef2a` adds ten ingredients and ten nutrition records after
[the three toast foods](starter-toast.md#measurements-and-evidence). Together
they cover the default breakfast, lunch and dinner ideas. The migration creates
no user recipes, diary entries, stock, plans, diet labels or allergen evidence.
The [toast API](starter-toast.md#api-and-replay-behavior) still takes exactly
three foods. The measured lunch and dinner use the same managed catalogue
and owner-scoped save path. No additional migration is needed.

## Food identity and quantities

The [frozen snapshot](../backend/app/db/ddl/starter_catalog_v1.py) lists the
ingredient and nutrition UUIDs, names, categories and values per 100 g of
edible input. It imports the original toast records unchanged. Use the same
[USDA SR28 archive and checksum](starter-toast.md#measurements-and-evidence)
as the toast. Match the five-character NDB number in `FOOD_DES`, nutrients
208/203/204/205 in `NUT_DATA` and the household measures in `WEIGHT`.
The migration has no network dependency.

| Flutter key | NDB | Weighed form | Lunch (g) | Dinner (g) |
| --- | --- | --- | ---: | ---: |
| `buckwheat` | 20009 | Roasted dry groats | 60 | — |
| `chicken` | 05062 | Raw skinless, boneless breast | 130 | — |
| `broccoli` | 11090 | Raw, edible portion | 150 | — |
| `oil` | 04053 | Olive oil | 4.50 | 4.50 |
| `water` | 14411 | Drinking water | 150 | 140 |
| `salmon` | 15236 | Raw farmed Atlantic salmon fillet | — | 130 |
| `rice` | 20444 | Dry white long-grain rice, unenriched | — | 60 |
| `edamame` | 11211 | Shelled and frozen, weighed before cooking | — | 60 |
| `carrot` | 11124 | Raw, trimmed | — | 60 |
| `cucumber` | 11205 | Raw with peel | — | 60 |

The [starter recipes](../frontend/lib/features/starter/domain/starter_recipe.dart)
use 5 ml of oil per meal. For the reference calculation, one 5 ml measure
corresponds to one SR28 teaspoon (4.50 g), with all oil counted. One litre of
water weighs 1,000 g here. Water has four explicit zero values. A missing row
cannot establish zero. Weights describe inputs. Cooked yields and actual oil
retention still need kitchen measurements.

| Reference serving | kcal | Protein (g) | Fat (g) | Carbs (g) |
| --- | ---: | ---: | ---: | ---: |
| `toast`, two eggs | 432.28 | 22.13 | 23.48 | 34.88 |
| `greens` | 454.38 | 40.52 | 10.09 | 54.93 |
| `salmonBowl` | 628.18 | 38.50 | 25.39 | 60.46 |
| One serving of each | 1514.84 | 101.15 | 58.96 | 150.27 |

These are calculation fixtures. An actual plan can adjust servings. Wheat,
egg, fish and soy require attention. SR28 nutrient data alone cannot verify
allergen absence. The existing eligibility checks still require specific
evidence for each ingredient and each allergy in the profile.

## Saving the first three dishes

The user can review weights while cooking or choose dishes from the plan
form. The form keeps the selected day or range and meal slots. With no
preview yet it offers the selected slots. After a library rejection it uses
the [missing slots](ai-meal-plan-preview.md#explaining-unavailable-meals)
when available. Only the three measured dishes have a save action. A snack
needs a personal recipe or a change to the selection.

The plan picker checks the profile before requesting nutrition. It withholds
personal choices for allergies, an incompatible diet, an unresolved dislike
or a pending or failed profile read. An exact excluded food removes every
dish containing it. A user can still inspect the general collection. A recipe
saved manually must pass the server's own plan checks.

All routes use authenticated `POST /api/v2/recipes/starter/{slug}/preview`
and `…/{slug}/save`. These calls are independent of the model provider.
The following quantities describe one serving.

| Slug | Meal | Minutes | Required quantities and defaults shown in the app |
| --- | --- | ---: | --- |
| [`toast`](starter-toast.md#api-and-replay-behavior) | breakfast | 15 | `eggs_per_serving=2`, `slice_g=32`, `egg_g=50`, `avocado_g=80` |
| `greens` | lunch | 25 | `buckwheat_g=60`, `chicken_g=130`, `broccoli_g=150`, `oil_ml=5`, `water_ml=150` |
| `salmon-bowl` | dinner | 30 | `salmon_g=130`, `rice_g=60`, `edamame_g=60`, `carrot_g=60`, `cucumber_g=60`, `oil_ml=5`, `water_ml=140` |

Send whole numbers and `servings` from 1 to 6. Lunch and dinner accept
1–1,000 g of each solid, 1–100 ml of oil and 1–2,000 ml of water. The
server resolves all product IDs, converts volumes to grams and checks
the entire composition before calculating. It rejects extra fields such as
nutrition, an owner ID or a caller-selected slot. The toast contract and
saved variant keys are unchanged.

A preview returns the per-serving amounts, the saved ID and timestamp if
present, and totals for each half serving through the whole batch. Lunch
and dinner include `meal_type`, `servings` and decimal strings such as
`"4.50"` for `grams_per_serving`. `nutrition_by_half_serving` scales the
ingredients before rounding. `recipe_nutrition_by_half_serving` scales
the rounded recipe totals. Half a default lunch has 5.04 g of fat by
ingredients and 5.05 g in the saved recipe. The UI shows yield in servings
until cooked weight has been measured.

**Save to my recipes** adds the localized `title` and three `steps`
to the preview inputs. The server stores grams for the entire batch and
returns HTTP 200 with a personal `RecipeRead`. A nutrition write lock and
the existing unique index protect each owner's variant. The lunch and
dinner keys include the slug, version, serving count and ordered weights
in tenths of a gram. Their maximum length fits `starter_key` (64 characters).
A lost response, repeated tap or change of language returns the same ID
and preserves the original text. Saving, listing and reopening the recipe
all return ingredients in template order, regardless of database row order.
Editing a personal copy detaches its key and ends template ordering. A later
save can create a fresh copy without overwriting the edit.

Hearts are device favorites. Opening the picker, saving a dish and returning
to the form create no diary entries or pantry changes. **Generate preview**
and **Save plan** each require a separate action. The existing explicit
toast diary action remains available after cooking.

[API scenarios](../backend/tests/test_starter_meals.py) cover real migrated
ingredients, an empty library, repeated and concurrent requests, re-login,
separate owners and a deterministic one-serving selector. The [Flutter
journey](../frontend/test/features/starter/first_plan_flow_test.dart) checks
a lost save response and recreates the app and providers before reopening
each recipe and the saved day. Device acceptance still needs a fresh verified
account, the migrated catalogue and an available plan provider.

## Search and writes

Authenticated `POST /api/v1/ingredients/search` recognizes English, Russian,
Ukrainian and Slovak starter labels, including `Белый рис, сухой` and
`Biela ryža v suchom stave`. A hint only affects search. The server still
returns the canonical name. The mobile client localizes all 13 managed
IDs and displays the SR28 badge only for matching source details and basis. Exact matching
follows the [existing identity policy](ingredient-identity.md).

The ingredient API returns `409 managed_ingredient` on PATCH or DELETE of
any of the 13 rows. A copied public source string grants no managed status.
A mismatched managed row prevents recipe creation, changes to the composition
and recalculation after an ordinary ingredient edit. These paths return
`409 starter_catalog_unavailable` and roll back together. The check is scoped
to the foods in that recipe. The toast still works with its original three
records. A missing ordinary recipe ingredient keeps its existing 404 response.

## Personal suggestions and the general collection

The starter picker, matching recipes and Today use the same in-memory profile
read as the dashboard targets. They hide personalized ideas during a reload,
after a failed read and while the account is unverified. Saving food preferences
triggers a new read, including when a lost response leaves the write uncertain.
The general collection stays available for inspection. Its label explains that
the recipes have not been checked against the profile. A saved plan, favorite,
diary entry or manual recipe selection is never rewritten by this filter.

All 13 local recipes lack verified allergen coverage and a confirmed diet
label. A declared allergy blocks every local suggestion. A diet other than
an empty value or `balanced` also blocks them. A saved recipe can still qualify
through the [server checks](ai-meal-plan-preview.md#verified-allergen-information).
Opening a recipe in the general collection keeps the warning visible.

For dislikes, check every ingredient including water and oil. Those two foods
are excluded only from the picker’s count of extra groceries. Match whole
labels across English, Russian, Ukrainian and Slovak, retaining the original
text in the profile. For example, `Eggs`, `Яйца`, `Яйця` and `Vajcia` exclude
the same local product and the managed egg UUID. A similar public product
does not inherit that UUID. Its exact name still counts as an exclusion.
Partial search hints and names such as `egg powder` cannot identify an egg.
The app prompts users to clarify unknown dislikes and offers a product picker
in the dislikes field. The selection becomes a preference only on explicit save.
Allergen keys remain separate from product labels.

Keep the [reviewed backend names](../backend/app/services/starter_preferences.py)
in sync with the [local labels](../frontend/lib/features/starter/presentation/starter_filter.dart)
when editing the catalogue. Test the same product in each language, including
switching languages after making a selection. The suggestion endpoints expose
[optional reason codes](ai-meal-plan-preview.md#explaining-unavailable-meals).

## Deployment and rollback

1. Check the target against both UUIDs and the normalized names in the
   snapshot. Coordinate the deployment so older workers cannot edit the ten
   new rows during the rollout. An older API only protects the toast IDs.
2. Run the normal transactional Alembic upgrade. Name or key conflicts, reuse
   of a historical meal component ID and changes to the original toast data
   abort the installation. Do not merge demo foods by name. A repeated online
   `alembic upgrade head` checks all 13 pairs again without overwriting data.
3. Check `alembic current` and `alembic check`. Read the 13 IDs from
   `GET /api/v1/ingredients/{ingredient_id}` and compare both UUIDs, source,
   name, category, portion and four nutrients. A successful health check alone
   cannot verify these values.
4. Downgrading to `9fc01d08bb18` removes only the ten new pairs. Changes to
   the catalogue, or a reference to a new food in a recipe, pantry, ingredient
   log, composed meal or allergen record, block rollback. Keep the data and
   prepare a forward correction. A saved toast on its own does not block this
   downgrade.

The [API tests](../backend/tests/test_starter_catalog.py) use the migrated
PostgreSQL schema. The [migration tests](../backend/tests/test_starter_catalog_migration.py)
cover conflicts, repeated runs and data preservation. Use the isolated
test-database workflow in [AGENTS.md](../AGENTS.md#verification).

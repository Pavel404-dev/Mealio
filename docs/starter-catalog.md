# Starter catalogue for the first day

Revision `11efc3fcef2a` adds ten ingredients and ten nutrition records after
[the three toast foods](starter-toast.md#measurements-and-evidence). Together
they cover the default breakfast, lunch and dinner ideas. The migration creates
no user recipes, diary entries, stock, plans, diet labels or allergen evidence.
The [toast API](starter-toast.md#api-and-replay-behavior) still takes exactly
three foods. Lunch and dinner remain local starter ideas. The existing personal
recipe API can use the new ingredient IDs in grams.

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

## Search and writes

Authenticated `POST /api/v1/ingredients/search` recognizes English, Russian,
Ukrainian and Slovak starter labels, including `Белый рис, сухой` and
`Biela ryža v suchom stave`. A hint only affects search. The server still
returns the canonical name. The current mobile client has special display
translations and source badges for the three toast IDs only. Exact matching
follows the [existing identity policy](ingredient-identity.md).

The ingredient API returns `409 managed_ingredient` on PATCH or DELETE of
any of the 13 rows. A copied public source string grants no managed status.
A mismatched managed row prevents recipe creation, changes to the composition
and recalculation after an ordinary ingredient edit. These paths return
`409 starter_catalog_unavailable` and roll back together. The check is scoped
to the foods in that recipe. The toast still works with its original three
records. A missing ordinary recipe ingredient keeps its existing 404 response.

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

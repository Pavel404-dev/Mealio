# Food diary

The diary records actual consumption from saved recipes, with its own entries
and daily totals.

## Date, portion and source

- Flutter sends the UTC instants for the selected local midnight and the next
  local midnight to `GET /api/v1/food-log?start=…&end=…`. The start is included
  and the end is excluded. A daylight saving transition can make the interval
  shorter or longer than 24 hours. The server accepts positive intervals up
  to 26 hours. Changing the device time zone can move a recorded instant to
  another calendar day.
- `POST /api/v1/food-log` accepts a saved recipe ID, a request UUID reused for
  retries, an offset-aware consumption timestamp and 0.01 to 12 servings at
  hundredth precision. The entry stores the recipe title, whole-recipe
  nutrition and serving count at the time of recording. If any ingredient
  lacks nutrition data, the request fails with `incomplete_recipe_nutrition`.
- `PATCH /api/v1/food-log/{id}` accepts a new consumption time, a new portion
  or both. It rescales the stored recipe values. Recipe edits and deletion
  preserve the diary history. `DELETE` removes the entry.
- All queries and changes are scoped to the signed-in user. While an entry
  exists, retrying its original request UUID and inputs returns that entry.
  Using the same UUID with different inputs returns HTTP 409.

Daily totals sum the exact scaled contributions before rounding once to
hundredths. Three entries worth one-third of a kcal display 0.33 kcal each
and total 1.00 kcal.

## QA example

Log one portion of the two-serving chicken, buckwheat and broccoli recipe
with 933 kcal for the whole recipe. Check that the selected day gains
466.50 kcal. Editing the entry to 0.5 servings should reduce the contribution
to 233.25 kcal. After deleting the entry, reopen the diary and check the
original daily total.

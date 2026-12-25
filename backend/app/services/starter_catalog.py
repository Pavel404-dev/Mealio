"""Verify managed rows before using them to calculate a recipe."""

from uuid import UUID

from fastapi import HTTPException, status

from app.db.ddl.starter_catalog_v1 import FOODS, SOURCE
from app.models.ingredient import Ingredient

_BY_ID = {food.id: food for food in FOODS}


def checked_recipe_ingredients(
    rows: list[Ingredient], *, required: frozenset[UUID] = frozenset()
) -> dict[UUID, Ingredient]:
    # Only the current template's IDs are mandatory. Ordinary recipe inputs
    # keep their existing missing-ID handling and public nutrition semantics.
    catalog = {row.id: row for row in rows}
    if len(catalog) != len(rows) or not required.issubset(catalog):
        raise _unavailable()
    for item in rows:
        require_managed_food_match(item)
    return catalog


def require_managed_food_match(item: Ingredient) -> None:
    food = _BY_ID.get(item.id)
    if food is None:
        return
    value = item.nutrition_value
    if (
        item.name != food.name
        or item.category != food.category
        or value is None
        or value.id != food.nutrition_id
        or value.portion_g != 100
        or value.calories != food.calories
        or value.protein_g != food.protein_g
        or value.carbs_g != food.carbs_g
        or value.fat_g != food.fat_g
        or value.source_name != SOURCE
        or value.source_reference != food.reference
    ):
        raise _unavailable()


def _unavailable() -> HTTPException:
    return HTTPException(
        status.HTTP_409_CONFLICT, detail={"code": "starter_catalog_unavailable"}
    )

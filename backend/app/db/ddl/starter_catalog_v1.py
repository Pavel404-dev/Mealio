"""Frozen SR28 catalogue for revision 11efc3fcef2a. Change by new revision only."""

from decimal import Decimal
from uuid import UUID

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

from app.db.ddl.starter_toast_v1 import (
    FOODS as TOAST_FOODS,
    SOURCE as SOURCE,
    ToastFood as CatalogFood,
)

# One edible input per NDB number. All four fields are required, even for
# water. Keep the two original toast UUIDs per food and their source unchanged.
BUCKWHEAT = CatalogFood(
    UUID("5d6a945f-826f-5502-9b6c-dedb2613a4a9"),
    UUID("83eb3635-367c-5517-afd9-861055aa12d2"),
    "Buckwheat groats (roasted, dry)",
    "Grains",
    "20009",
    calories=Decimal("346.00"),
    protein_g=Decimal("11.73"),
    carbs_g=Decimal("74.95"),
    fat_g=Decimal("2.71"),
)
CHICKEN = CatalogFood(
    UUID("d8a6227b-7d60-564a-be3f-de53de7c646c"),
    UUID("da91f56b-1aea-5e3c-9bec-1e4373bf5c29"),
    "Chicken breast (raw, skinless, boneless)",
    "Poultry",
    "05062",
    calories=Decimal("120.00"),
    protein_g=Decimal("22.50"),
    carbs_g=Decimal("0.00"),
    fat_g=Decimal("2.62"),
)
BROCCOLI = CatalogFood(
    UUID("0c915da6-6f2b-52e1-a07c-4db32026b0c3"),
    UUID("865a03e5-f017-5b6e-88a4-2fdd8b916076"),
    "Broccoli (raw, edible portion)",
    "Vegetables",
    "11090",
    calories=Decimal("34.00"),
    protein_g=Decimal("2.82"),
    carbs_g=Decimal("6.64"),
    fat_g=Decimal("0.37"),
)
OIL = CatalogFood(
    UUID("4e30baf9-c4c4-5d90-a7be-c6850ddd8bff"),
    UUID("57b22e47-d37c-519e-b86d-5dbb9c6fabf0"),
    "Olive oil (salad or cooking)",
    "Oils",
    "04053",
    calories=Decimal("884.00"),
    protein_g=Decimal("0.00"),
    carbs_g=Decimal("0.00"),
    fat_g=Decimal("100.00"),
)
WATER = CatalogFood(
    UUID("1c4e6c64-76c0-58ea-8e58-f7310ec212ec"),
    UUID("dc5436c7-a59c-5965-b1dd-e7b9c96bd0e7"),
    "Drinking water (tap)",
    "Beverages",
    "14411",
    calories=Decimal("0.00"),
    protein_g=Decimal("0.00"),
    carbs_g=Decimal("0.00"),
    fat_g=Decimal("0.00"),
)
SALMON = CatalogFood(
    UUID("d3f4402a-8227-5359-96a0-5fd9b6923c9b"),
    UUID("c9c5e91e-7605-5f30-bcbd-b17ea84aa903"),
    "Atlantic salmon (farmed, raw fillet)",
    "Fish",
    "15236",
    calories=Decimal("208.00"),
    protein_g=Decimal("20.42"),
    carbs_g=Decimal("0.00"),
    fat_g=Decimal("13.42"),
)
RICE = CatalogFood(
    UUID("9de3c9f4-93eb-560f-bc5c-8408e4f0a032"),
    UUID("7b8334b8-fcff-5edc-8acf-4ec498c36fac"),
    "White long-grain rice (dry, unenriched)",
    "Grains",
    "20444",
    calories=Decimal("365.00"),
    protein_g=Decimal("7.13"),
    carbs_g=Decimal("79.95"),
    fat_g=Decimal("0.66"),
)
EDAMAME = CatalogFood(
    UUID("7071e973-9e0b-5da3-90d5-aac9635595ba"),
    UUID("ef5c6ff4-f2ac-5752-9a85-5a9edecd2b6e"),
    "Edamame (shelled, frozen, unprepared)",
    "Legumes",
    "11211",
    calories=Decimal("109.00"),
    protein_g=Decimal("11.22"),
    carbs_g=Decimal("7.61"),
    fat_g=Decimal("4.73"),
)
CARROT = CatalogFood(
    UUID("22b0588a-7c2e-5a6f-a9bc-2b235a539242"),
    UUID("ae597c3b-7fef-5a84-ba0b-c44f1cbb85ad"),
    "Carrots (raw, trimmed)",
    "Vegetables",
    "11124",
    calories=Decimal("41.00"),
    protein_g=Decimal("0.93"),
    carbs_g=Decimal("9.58"),
    fat_g=Decimal("0.24"),
)
CUCUMBER = CatalogFood(
    UUID("91a7d2a3-e4e8-536e-bfe6-5354c07975a0"),
    UUID("7ed0b161-4582-50f2-8003-c6d9d5e0dfd3"),
    "Cucumber (raw, with peel)",
    "Vegetables",
    "11205",
    calories=Decimal("15.00"),
    protein_g=Decimal("0.65"),
    carbs_g=Decimal("3.63"),
    fat_g=Decimal("0.11"),
)

NEW_FOODS = (
    BUCKWHEAT,
    CHICKEN,
    BROCCOLI,
    OIL,
    WATER,
    SALMON,
    RICE,
    EDAMAME,
    CARROT,
    CUCUMBER,
)
FOODS = TOAST_FOODS + NEW_FOODS
FOOD_IDS = frozenset(food.id for food in FOODS)


def validation_sql() -> str:
    """Check all 13 pairs in one statement, including offline Alembic SQL."""
    # A PostgreSQL DO block cannot bind parameters. Render only the frozen
    # literals, never names or source strings read from the database.
    expected = ",\n".join(
        str(
            sa.tuple_(
                str(f.id),
                str(f.nutrition_id),
                f.name,
                f.category,
                100,
                f.calories,
                f.protein_g,
                f.carbs_g,
                f.fat_g,
                SOURCE,
                f.reference,
            ).compile(
                dialect=postgresql.dialect(), compile_kwargs={"literal_binds": True}
            )
        )
        for f in FOODS
    )
    return f"""DO $$ BEGIN
        IF (SELECT count(*) FROM (VALUES {expected}) AS expected(
                id, nutrition_id, name, category, portion_g, calories,
                protein_g, carbs_g, fat_g, source_name, source_reference)
            JOIN ingredients i ON i.id = expected.id::uuid
            JOIN nutrition_values n ON n.ingredient_id = i.id
                AND n.id = expected.nutrition_id::uuid
            WHERE (i.name, i.category, n.portion_g, n.calories,
                   n.protein_g, n.carbs_g, n.fat_g, n.source_name, n.source_reference)
                = (expected.name, expected.category, expected.portion_g,
                   expected.calories, expected.protein_g, expected.carbs_g,
                   expected.fat_g, expected.source_name, expected.source_reference)
        ) <> {len(FOODS)} THEN
            RAISE EXCEPTION 'Starter catalog missing or changed';
        END IF;
    END $$"""

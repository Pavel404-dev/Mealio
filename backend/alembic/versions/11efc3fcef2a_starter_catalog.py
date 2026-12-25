"""Add the ten measured foods for the first lunch and dinner."""

import sqlalchemy as sa
from alembic import op

from app.db.ddl.starter_catalog_v1 import NEW_FOODS, SOURCE, validation_sql

revision = "11efc3fcef2a"
down_revision = "9fc01d08bb18"
branch_labels = None
depends_on = None

_IDS = ", ".join(f"'{f.id}'" for f in NEW_FOODS)


def _protect_meal_history() -> None:
    # Meal components intentionally keep a historical UUID without a foreign
    # key. Neither installation nor rollback may reuse such an identity.
    op.execute(
        f"""DO $$ BEGIN
            IF EXISTS (SELECT 1 FROM food_log_meal_ingredients
                       WHERE ingredient_id IN ({_IDS})) THEN
                RAISE EXCEPTION 'Starter ingredients in meal history';
            END IF;
        END $$"""
    )


def upgrade() -> None:
    op.execute(
        "LOCK TABLE ingredients, nutrition_values, food_log_meal_ingredients "
        "IN SHARE ROW EXCLUSIVE MODE"
    )
    _protect_meal_history()
    # The primary keys and the existing normalized-name index reject collisions.
    # No upsert, name lookup or adoption of previously public nutrition data.
    op.bulk_insert(
        sa.table(
            "ingredients",
            sa.column("id", sa.Uuid()),
            sa.column("name", sa.String()),
            sa.column("category", sa.String()),
        ),
        [{"id": f.id, "name": f.name, "category": f.category} for f in NEW_FOODS],
    )
    op.bulk_insert(
        sa.table(
            "nutrition_values",
            sa.column("id", sa.Uuid()),
            sa.column("ingredient_id", sa.Uuid()),
            sa.column("portion_g", sa.Numeric()),
            sa.column("calories", sa.Numeric()),
            sa.column("protein_g", sa.Numeric()),
            sa.column("carbs_g", sa.Numeric()),
            sa.column("fat_g", sa.Numeric()),
            sa.column("source_name", sa.String()),
            sa.column("source_reference", sa.String()),
        ),
        [
            {
                "id": f.nutrition_id,
                "ingredient_id": f.id,
                "portion_g": 100,
                "calories": f.calories,
                "protein_g": f.protein_g,
                "carbs_g": f.carbs_g,
                "fat_g": f.fat_g,
                "source_name": SOURCE,
                "source_reference": f.reference,
            }
            for f in NEW_FOODS
        ],
    )
    # Validate both the inherited toast rows and the new rows before commit.
    op.execute(validation_sql())


def downgrade() -> None:
    # Guard the same rows against concurrent writers until the DELETE commits.
    # An unrelated saved toast does not prevent this data-only downgrade.
    op.execute(
        "LOCK TABLE ingredients, nutrition_values, recipe_ingredients, "
        "user_ingredients, food_log_entries, food_log_meal_ingredients, "
        "ingredient_allergen_verifications IN SHARE ROW EXCLUSIVE MODE"
    )
    op.execute(validation_sql())
    _protect_meal_history()
    op.execute(
        f"""DO $$ BEGIN
            IF EXISTS (SELECT 1 FROM recipe_ingredients WHERE ingredient_id IN ({_IDS}))
               OR EXISTS (SELECT 1 FROM user_ingredients WHERE ingredient_id IN ({_IDS}))
               OR EXISTS (SELECT 1 FROM food_log_entries WHERE ingredient_id IN ({_IDS}))
               OR EXISTS (SELECT 1 FROM ingredient_allergen_verifications
                          WHERE ingredient_id IN ({_IDS})) THEN
                RAISE EXCEPTION 'Starter ingredients in use prevent downgrade';
            END IF;
        END $$"""
    )
    op.execute(f"DELETE FROM ingredients WHERE id IN ({_IDS})")

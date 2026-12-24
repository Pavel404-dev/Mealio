"""Link the first starter recipe to three versioned catalog entries."""

import sqlalchemy as sa
from alembic import op

from app.db.ddl.starter_toast_v1 import FOODS, SOURCE

revision = "9fc01d08bb18"
down_revision = "72e8fb14c001"
branch_labels = None
depends_on = None

_INDEX = "uq_recipes_owner_starter"


def upgrade() -> None:
    op.add_column("recipes", sa.Column("starter_key", sa.String(64), nullable=True))
    op.create_index(
        _INDEX,
        "recipes",
        ["created_by_user_id", "starter_key"],
        unique=True,
        postgresql_where=sa.text("starter_key IS NOT NULL"),
    )
    # Fail atomically on an identity collision. A similar public record is
    # never promoted, merged or rewritten. No existing recipe is recalculated.
    ingredients = sa.table(
        "ingredients",
        sa.column("id", sa.Uuid()),
        sa.column("name", sa.String()),
        sa.column("category", sa.String()),
    )
    nutrition = sa.table(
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
    )
    op.bulk_insert(
        ingredients,
        [{"id": f.id, "name": f.name, "category": f.category} for f in FOODS],
    )
    op.bulk_insert(
        nutrition,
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
            for f in FOODS
        ],
    )


def downgrade() -> None:
    # Never detach a user's history, lose a personalised recipe identity,
    # or delete allergen evidence to make a rollback succeed.
    ids = ", ".join(f"'{food.id}'" for food in FOODS)
    # PostgreSQL DO blocks cannot bind parameters. Compile only the immutable
    # migration literals, including when generating an offline rollback.
    expected = ", ".join(
        str(
            sa.tuple_(
                str(f.id),
                f.name,
                f.category,
                str(f.nutrition_id),
                100,
                f.calories,
                f.protein_g,
                f.carbs_g,
                f.fat_g,
                SOURCE,
                f.reference,
            ).compile(
                dialect=op.get_context().dialect, compile_kwargs={"literal_binds": True}
            )
        )
        for f in FOODS
    )
    op.execute(
        "LOCK TABLE recipes, ingredients, nutrition_values, recipe_ingredients, "
        "user_ingredients, food_log_entries, food_log_meal_ingredients, "
        "ingredient_allergen_verifications IN SHARE ROW EXCLUSIVE MODE"
    )
    op.execute(
        f"""DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM recipes WHERE starter_key IS NOT NULL)
           OR EXISTS (SELECT 1 FROM recipe_ingredients WHERE ingredient_id IN ({ids}))
           OR EXISTS (SELECT 1 FROM user_ingredients WHERE ingredient_id IN ({ids}))
           OR EXISTS (SELECT 1 FROM food_log_entries WHERE ingredient_id IN ({ids}))
           OR EXISTS (SELECT 1 FROM food_log_meal_ingredients WHERE ingredient_id IN ({ids}))
           OR EXISTS (SELECT 1 FROM ingredient_allergen_verifications WHERE ingredient_id IN ({ids}))
        THEN RAISE EXCEPTION 'Starter ingredients in use prevent downgrade';
        END IF;
        IF (SELECT count(*) FROM ingredients i
            JOIN nutrition_values n ON n.ingredient_id = i.id
            WHERE (i.id::text, i.name, i.category, n.id::text, n.portion_g,
                   n.calories, n.protein_g, n.carbs_g, n.fat_g,
                   n.source_name, n.source_reference) IN ({expected})) <> {len(FOODS)}
        THEN RAISE EXCEPTION 'Starter catalog changed, refusing downgrade';
        END IF;
        END $$"""
    )
    op.execute(f"DELETE FROM ingredients WHERE id IN ({ids})")
    op.drop_index(_INDEX, table_name="recipes")
    op.drop_column("recipes", "starter_key")

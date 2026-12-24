"""Frozen SR28 identifiers and edible weights basis for revision 9fc01d08bb18.

Upgrades use this snapshot offline. Never replace an entry by looking up a
similar name. Corrections require a new version, not edits to this snapshot.
"""

from dataclasses import dataclass
from decimal import Decimal
from uuid import UUID

SOURCE = "USDA National Nutrient Database, Standard Reference 28"


@dataclass(frozen=True)
class ToastFood:
    id: UUID
    nutrition_id: UUID
    name: str
    category: str
    ndb: str
    calories: Decimal
    protein_g: Decimal
    carbs_g: Decimal
    fat_g: Decimal

    @property
    def reference(self) -> str:
        return f"USDA SR28, NDB No. {self.ndb}"


# SR28 NUT_DATA 208, 203, 205, 204 (kcal, protein, carbohydrate, fat) per 100 g.
BREAD = ToastFood(
    UUID("6acac2a2-272e-485f-a428-f940eeca8304"),
    UUID("0bd04976-62e3-45ad-9741-c6447de1b8dc"),
    "Whole-wheat bread (before toasting)",
    "Bread",
    "18075",
    Decimal("252"),
    Decimal("12.45"),
    Decimal("42.71"),
    Decimal("3.50"),
)
AVOCADO = ToastFood(
    UUID("b88c7b19-2e3d-490a-8658-e15dd390622b"),
    UUID("9f6c37bc-f1cf-40fb-a775-23bd572d7c19"),
    "Avocado (raw flesh)",
    "Fruit",
    "09037",
    Decimal("160"),
    Decimal("2.00"),
    Decimal("8.53"),
    Decimal("14.66"),
)
EGG = ToastFood(
    UUID("76f87fa5-9cea-488c-87aa-6bdd7694595b"),
    UUID("87d40a5f-b2ba-4429-81fa-6ddd995fb4a2"),
    "Egg (whole, raw, without shell)",
    "Eggs",
    "01123",
    Decimal("143"),
    Decimal("12.56"),
    Decimal("0.72"),
    Decimal("9.51"),
)
FOODS = (BREAD, AVOCADO, EGG)
FOOD_IDS = frozenset(food.id for food in FOODS)

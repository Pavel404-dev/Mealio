"""Exact exclusion labels for managed foods. Search hints are not identities."""

from uuid import UUID

from app.db.ddl import starter_catalog_v1 as catalog
from app.db.ddl.starter_toast_v1 import AVOCADO, BREAD, EGG

# Only complete product labels and reviewed singulars, never stems or substrings.
# These can veto a candidate. They cannot establish allergen absence.
_LABELS = {
    BREAD: (
        "Bread",
        "Whole-wheat bread",
        "Хлеб",
        "Цельнозерновой хлеб",
        "Хліб",
        "Цільнозерновий хліб",
        "Chlieb",
        "Celozrnný chlieb",
    ),
    AVOCADO: (
        "Avocado",
        "Avocado flesh",
        "Авокадо",
        "Мякоть авокадо",
        "М’якоть авокадо",
        "Avokádo",
        "Dužina avokáda",
    ),
    EGG: (
        "Egg",
        "Eggs",
        "Eggs without shells",
        "Яйцо",
        "Яйца",
        "Яйца без скорлупы",
        "Яйце",
        "Яйця",
        "Яйця без шкаралупи",
        "Vajce",
        "Vajcia",
        "Vajcia bez škrupiny",
    ),
    catalog.BUCKWHEAT: (
        "Buckwheat",
        "Buckwheat, dry",
        "Гречка",
        "Гречка, сухая",
        "Гречка, суха",
        "Pohánka",
        "Suchá pohánka",
    ),
    catalog.CHICKEN: (
        "Chicken",
        "Chicken breast",
        "Курица",
        "Куриное филе",
        "Куриная грудка",
        "Курка",
        "Куряче філе",
        "Куряча грудка",
        "Kuracie mäso",
        "Kuracie prsia",
    ),
    catalog.BROCCOLI: ("Broccoli", "Брокколи", "Броколі", "Brokolica"),
    catalog.OIL: ("Olive oil", "Оливковое масло", "Оливкова олія", "Olivový olej"),
    catalog.WATER: ("Water", "Вода", "Voda"),
    catalog.SALMON: (
        "Salmon",
        "Salmon fillet",
        "Лосось",
        "Филе лосося",
        "Філе лосося",
        "Losos",
        "Filet z lososa",
    ),
    catalog.RICE: (
        "Rice",
        "White rice, dry",
        "Рис",
        "Белый рис, сухой",
        "Білий рис, сухий",
        "Ryža",
        "Biela ryža v suchom stave",
    ),
    catalog.EDAMAME: (
        "Edamame",
        "Shelled edamame",
        "Эдамаме",
        "Очищенные бобы эдамаме",
        "Едамаме",
        "Очищені боби едамаме",
        "Lúpané edamame",
    ),
    catalog.CARROT: ("Carrot", "Carrots", "Морковь", "Морква", "Mrkva"),
    catalog.CUCUMBER: (
        "Cucumber",
        "Огурец",
        "Огурцы",
        "Огірок",
        "Огірки",
        "Uhorka",
    ),
}


def _label(value: str) -> str:
    return " ".join(value.casefold().replace("’", "'").split())


_BY_LABEL = {
    _label(label): food.id
    for food, labels in _LABELS.items()
    for label in (food.name, *labels)
}


def excluded_starter_ids(names: set[str]) -> set[UUID]:
    return {food_id for name in names if (food_id := _BY_LABEL.get(_label(name)))}

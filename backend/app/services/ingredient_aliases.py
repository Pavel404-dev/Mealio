"""Reviewed search hints for managed foods. Never used for exact identity."""

import re
import unicodedata
from uuid import UUID

from app.db.ddl import starter_catalog_v1 as catalog
from app.db.ddl.starter_toast_v1 import AVOCADO, BREAD, EGG

# One prepared/raw interpretation per hint. Words describing another product
# (e.g. rye, oil or powdered egg) must not disappear during matching.
_HINTS = {
    BREAD.id: (
        "whole wheat bread wholegrain wholemeal slice slices",
        "цельнозерновой цельнозернового хлеб хлеба ломтик ломтика ломтиков",
        "цільнозерновий цільнозернового хліб хліба скибка скибки",
        "celozrnný chlieb chleba krajec krajce",
    ),
    AVOCADO.id: (
        "avocado avocados raw flesh",
        "авокадо мякоть",
        "авокадо м’якоть",
        "avokádo avokáda dužina",
        "авакадо",
    ),
    EGG.id: (
        "egg eggs whole raw without shell shells",
        "яйцо яйца яиц яйцом куриное куриные сырое сырые без скорлупы",
        "яйце яйця яєць яйцем куряче курячі сире сирі без шкаралупи",
        "vajce vajcia vajec vajíčko vajíčka surové bez škrupiny",
    ),
    catalog.BUCKWHEAT.id: (
        "buckwheat groats roasted dry",
        "гречка гречки сухая сухой",
        "гречка гречки суха сухої",
        "suchá pohánka",
    ),
    catalog.CHICKEN.id: (
        "chicken breast raw skinless boneless",
        "курица куриная куриное грудка филе сырая сырое",
        "курка куряча куряче грудка філе сира сире",
        "kuracie mäso prsia surové",
    ),
    catalog.BROCCOLI.id: ("broccoli raw", "брокколи", "броколі", "brokolica"),
    catalog.OIL.id: ("olive oil", "оливковое масло", "оливкова олія", "olivový olej"),
    catalog.WATER.id: (
        "drinking water tap",
        "вода питьевая",
        "вода питна",
        "pitná voda",
    ),
    catalog.SALMON.id: (
        "atlantic salmon raw fillet farmed",
        "лосось лосося филе сырое сырой",
        "лосось лосося філе сире сирий",
        "filet z lososa losos",
    ),
    catalog.RICE.id: (
        "white rice long grain dry unenriched",
        "рис белый сухой длиннозёрный",
        "рис білий сухий довгозернистий",
        "biela ryža v suchom stave",
    ),
    catalog.EDAMAME.id: (
        "shelled edamame frozen unprepared",
        "очищенные бобы эдамаме замороженные",
        "очищені боби едамаме заморожені",
        "lúpané edamame",
    ),
    catalog.CARROT.id: ("carrots raw", "морковь", "морква", "mrkva"),
    catalog.CUCUMBER.id: (
        "cucumbers raw with peel",
        "огурец огурцы с кожурой",
        "огірок огірки зі шкіркою",
        "uhorka",
    ),
}


def _fold(value: str) -> str:
    return "".join(
        c
        for c in unicodedata.normalize("NFD", value.casefold())
        if not unicodedata.combining(c)
    )


def _words(value: str) -> tuple[str, ...]:
    return tuple(re.split(r"[\s'’\-]+", _fold(value.strip())))


_TERMS = {key: tuple(_words(hint) for hint in hints) for key, hints in _HINTS.items()}
_FOODS = {
    BREAD.id: _words("bread хлеб хлеба хліб хліба chlieb chleba"),
    AVOCADO.id: _words("avocado avocados авокадо авакадо avokádo avokáda"),
    EGG.id: _words(
        "egg eggs яйцо яйца яиц яйцом яйце яйця яєць яйцем vajce vajcia vajec vajíčko vajíčka"
    ),
    catalog.BUCKWHEAT.id: _words("buckwheat гречка гречки pohánka"),
    catalog.CHICKEN.id: _words(
        "chicken курица куриная куриное курка куряче куряча kuracie"
    ),
    catalog.BROCCOLI.id: _words("broccoli брокколи броколі brokolica"),
    catalog.OIL.id: _words("olive оливковое оливкова olivový"),
    catalog.WATER.id: _words("water вода voda"),
    catalog.SALMON.id: _words("salmon лосось лосося losos lososa"),
    catalog.RICE.id: _words("rice рис ryža"),
    catalog.EDAMAME.id: _words("edamame эдамаме едамаме"),
    catalog.CARROT.id: _words("carrots морковь морква mrkva"),
    catalog.CUCUMBER.id: _words("cucumbers огурцы огурец огірки огірок uhorka"),
}


def ingredient_aliases(search: str | None) -> list[UUID]:
    if not search or len(search) > 120:
        return []
    # The starter labels separate a food and its state with a comma.
    query = _words(search.replace(", ", " "))
    if not all(word.isalpha() for word in query) or query[0] in {
        "без",
        "bez",
        "without",
    }:
        return []
    return [
        key
        for key, labels in _TERMS.items()
        if any(
            len(part) >= 2 and noun.startswith(part)
            for part in query
            for noun in _FOODS[key]
        )
        and any(
            all(any(term.startswith(word) for term in words) for word in query)
            for words in labels
        )
    ]

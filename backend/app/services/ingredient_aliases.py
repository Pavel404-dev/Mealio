"""Reviewed search hints for managed foods. Never used for exact identity."""

import re
import unicodedata
from uuid import UUID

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
}


def ingredient_aliases(search: str | None) -> list[UUID]:
    if not search or len(search) > 120:
        return []
    query = _words(search)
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

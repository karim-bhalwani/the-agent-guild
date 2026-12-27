import unicodedata
from bisect import bisect_right
from itertools import chain


def split_words(value: str) -> tuple[str, ...]:
    """Split a name into normalized, casefolded words."""
    normalized = "".join(
        character for character in unicodedata.normalize("NFKC", value) if unicodedata.category(character) != "Cf"
    )
    words: list[str] = []
    current: list[str] = []
    for index, character in enumerate(normalized):
        if not character.isalnum():
            if current:
                words.append("".join(current).casefold())
                current = []
            continue
        previous = normalized[index - 1] if index else ""
        following = normalized[index + 1] if index + 1 < len(normalized) else ""
        if current and (
            (previous.isalpha() and character.isdigit())
            or (previous.isdigit() and character.isalpha())
            or (previous.islower() and character.isupper())
            or (previous.isupper() and character.isupper() and following.islower())
        ):
            words.append("".join(current).casefold())
            current = []
        current.append(character)
    if current:
        words.append("".join(current).casefold())
    return tuple(words)


class BlockedColumnMatcher:
    """Prepare configured entries once and match column names against them."""

    def __init__(self, names: tuple[str, ...], words: tuple[str, ...]) -> None:
        self.names = tuple("".join(split_words(name)) for name in names)
        self.words = tuple("".join(split_words(word)) for word in words)

    def is_blocked(self, value: str) -> bool:
        """Return whether a column name matches a configured entry."""
        parts = split_words(value)
        joined = "".join(parts)
        edges = {0}
        position = 0
        for part in parts:
            position += len(part)
            edges.add(position)

        ordered_edges = sorted(edges)
        entries = chain(((name, False) for name in self.names), ((word, True) for word in self.words))
        for entry, whole_words in entries:
            start = joined.find(entry)
            while start != -1:
                end = start + len(entry)
                if whole_words:
                    if start in edges and end in edges:
                        return True
                elif start in edges or end in edges or end <= ordered_edges[bisect_right(ordered_edges, start)]:
                    return True
                start = joined.find(entry, start + 1)
        return False

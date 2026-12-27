import re
import unicodedata

_EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
_PHONE = re.compile(r"(\+?1[ .-]?)?(?:\(\d{3}\)[ .-]?|\d{3}[ .-])\d{3}[ .-]\d{4}")
_SIN = re.compile(r"(?<![\d.])(?:\d{9}|\d{3}-\d{3}-\d{3}|\d{3} \d{3} \d{3})(?!\d|\.\d*[1-9])")
_SSN = re.compile(r"(?<!\d)\d{3}-\d{2}-\d{4}(?!\d)")
_DIGIT_GROUPS = re.compile(r"(?<![\d.])\d+(?:[ -]\d+)*(?!\d|\.\d*[1-9])")
_GROUP_SEPARATOR = re.compile(r"[ -]")
_GUID = re.compile(r"(?i)[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}")
_POSTAL = re.compile(
    r"(?<![A-Za-z0-9])[ABCEGHJ-NPRSTVXY]\d[ABCEGHJ-NPRSTV-Z][ -]?\d[ABCEGHJ-NPRSTV-Z]\d(?![A-Za-z0-9])",
    re.IGNORECASE,
)
_ZIP = re.compile(r"(?<![A-Za-z0-9])\d{5}-\d{4}(?![A-Za-z0-9])")
_CANARY = re.compile(r"CANARY-")
_WHITESPACE = re.compile(r"\s+")


def luhn_valid(digits: str) -> bool:
    """Return whether a nonempty string of digits passes the Luhn check."""
    if not digits.isdecimal():
        return False
    total = 0
    for index, character in enumerate(reversed(digits)):
        digit = int(character)
        if index % 2:
            digit *= 2
            if digit > 9:
                digit -= 9
        total += digit
    return total % 10 == 0


def _card_matches(value: str) -> bool:
    for match in _DIGIT_GROUPS.finditer(value):
        groups = _GROUP_SEPARATOR.split(match.group())
        for start in range(len(groups)):
            digits = ""
            for group in groups[start:]:
                digits += group
                if len(digits) > 19:
                    break
                if len(digits) >= 13 and luhn_valid(digits):
                    return True
    return False


def detect_pii(value: str) -> str | None:
    """Return the first detector matching a cell."""
    if not value.isascii():
        normalized = unicodedata.normalize("NFKC", value)
        characters = []
        for character in normalized:
            category = unicodedata.category(character)
            if category == "Cf":
                continue
            characters.append("-" if category == "Pd" or character == "\u2212" else character)
        value = "".join(characters)
    value = _WHITESPACE.sub(" ", value)
    if "@" in value and _EMAIL.search(value):
        return "email"
    if _PHONE.search(value):
        return "phone_nanp"
    numbers = _GUID.sub("GUID", value)
    if any(luhn_valid(_GROUP_SEPARATOR.sub("", match.group())) for match in _SIN.finditer(numbers)):
        return "sin"
    if _SSN.search(value):
        return "ssn"
    if _card_matches(numbers):
        return "card"
    if _POSTAL.search(value):
        return "postal_ca"
    if _ZIP.search(value):
        return "zip_plus4"
    if _CANARY.search(value):
        return "canary"
    return None
